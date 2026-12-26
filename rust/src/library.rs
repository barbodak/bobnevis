use crate::document::Document;
use crate::{Transcript, Word, title};
use anyhow::{Context, Result, ensure};
use rusqlite::{Connection, OptionalExtension, params};
use std::path::{Path, PathBuf};

pub struct Library(Connection);
#[derive(Clone, Debug)]
pub struct Entry {
    pub id: i64,
    pub path: PathBuf,
    pub title: String,
    pub language: String,
    pub duration: f64,
    pub tags: Vec<String>,
    pub people: Vec<String>,
    pub recording: bool,
    pub pinned: bool,
    pub archived: bool,
}
impl Library {
    pub fn open(path: &Path) -> Result<Self> {
        let db = Connection::open(path)?;
        db.execute_batch("PRAGMA foreign_keys=ON;
            CREATE TABLE IF NOT EXISTS clips(id INTEGER PRIMARY KEY, path TEXT NOT NULL, title TEXT NOT NULL, lang TEXT NOT NULL, duration REAL NOT NULL, created INTEGER DEFAULT(unixepoch()));
            CREATE TABLE IF NOT EXISTS words(clip INTEGER REFERENCES clips ON DELETE CASCADE,n INTEGER,start REAL,stop REAL,token TEXT,joined INTEGER,PRIMARY KEY(clip,n)) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS labels(clip INTEGER REFERENCES clips ON DELETE CASCADE,kind TEXT,value TEXT,PRIMARY KEY(clip,kind,value)) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS recordings(clip INTEGER PRIMARY KEY REFERENCES clips ON DELETE CASCADE, bytes INTEGER, pinned INTEGER DEFAULT 0, archived INTEGER DEFAULT 0);
            CREATE TABLE IF NOT EXISTS documents(clip INTEGER PRIMARY KEY REFERENCES clips ON DELETE CASCADE,body TEXT NOT NULL,spans BLOB NOT NULL);
            CREATE TABLE IF NOT EXISTS automatic_titles(clip INTEGER PRIMARY KEY REFERENCES clips ON DELETE CASCADE);
            CREATE TABLE IF NOT EXISTS pending(path TEXT PRIMARY KEY);
            CREATE TABLE IF NOT EXISTS dictations(id INTEGER PRIMARY KEY, created INTEGER NOT NULL DEFAULT(unixepoch()), body TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS preferences(key TEXT PRIMARY KEY,value TEXT NOT NULL);")?;
        Ok(Self(db))
    }
    pub fn preference(&self, key: &str) -> Result<Option<String>> {
        Ok(self
            .0
            .query_row("SELECT value FROM preferences WHERE key=?", [key], |r| {
                r.get(0)
            })
            .optional()?)
    }
    pub fn remember(&self, key: &str, value: &str) -> Result<()> {
        self.0.execute(
            "INSERT OR REPLACE INTO preferences VALUES(?,?)",
            [key, value],
        )?;
        Ok(())
    }
    pub fn keep_dictations(&self) -> Result<bool> {
        Ok(self.preference("history")?.as_deref() != Some("off"))
    }
    pub fn save_dictation(&self, text: &str) -> Result<()> {
        if !text.trim().is_empty() && self.keep_dictations()? {
            self.0
                .execute("INSERT INTO dictations(body) VALUES(?)", [text])?;
        }
        Ok(())
    }
    pub fn dictations(&self, offset: usize) -> Result<Vec<(i64, String, String)>> {
        let mut stmt=self.0.prepare("SELECT id,strftime('%Y-%m-%d   %H:%M',created,'unixepoch','localtime'),body FROM dictations ORDER BY id DESC LIMIT 31 OFFSET ?")?;
        Ok(stmt
            .query_map([offset], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?
            .collect::<rusqlite::Result<_>>()?)
    }
    pub fn remove_dictation(&self, id: i64) -> Result<()> {
        self.0.execute("DELETE FROM dictations WHERE id=?", [id])?;
        Ok(())
    }
    // Register before capturing. A crash at any subsequent step leaves a retry
    // entry until the complete transcript is committed in the same transaction.
    pub fn begin_capture(&self, wav: &Path) -> Result<()> {
        self.0.execute(
            "INSERT INTO pending(path) VALUES(?)",
            [wav.to_str().context("Unsupported path")?],
        )?;
        Ok(())
    }
    pub fn pending(&self) -> Result<Vec<PathBuf>> {
        let mut stmt = self
            .0
            .prepare("SELECT path FROM pending ORDER BY rowid DESC")?;
        Ok(stmt
            .query_map([], |r| Ok(PathBuf::from(r.get::<_, String>(0)?)))?
            .collect::<rusqlite::Result<_>>()?)
    }
    pub fn forget_pending(&self, path: &Path) -> Result<()> {
        self.0.execute(
            "DELETE FROM pending WHERE path=?",
            [path.to_str().context("Unsupported path")?],
        )?;
        Ok(())
    }
    pub fn document(&self, id: i64, t: &Transcript) -> Result<Document> {
        let row: Option<(String, Vec<u8>)> = self
            .0
            .query_row("SELECT body,spans FROM documents WHERE clip=?", [id], |r| {
                Ok((r.get(0)?, r.get(1)?))
            })
            .optional()?;
        let Some((body, bytes)) = row else {
            return Ok(Document::from_transcript(t));
        };
        let spans = bytes
            .chunks_exact(8)
            .map(|v| {
                (
                    u32::from_le_bytes(v[..4].try_into().unwrap()),
                    u32::from_le_bytes(v[4..].try_into().unwrap()),
                )
            })
            .collect();
        Ok(Document { body, spans })
    }
    pub fn write_document(&mut self, id: i64, d: &Document) -> Result<Option<String>> {
        let data = d
            .spans
            .iter()
            .flat_map(|(a, b)| a.to_le_bytes().into_iter().chain(b.to_le_bytes()))
            .collect::<Vec<_>>();
        let tx = self.0.transaction()?;
        tx.execute(
            "INSERT OR REPLACE INTO documents(clip,body,spans) VALUES(?,?,?)",
            params![
                id,
                if d.body.trim().is_empty() {
                    ""
                } else {
                    d.body.as_str()
                },
                data
            ],
        )?;
        let mut title = None;
        if d.spans.is_empty() && !d.body.trim().is_empty() {
            let line = d
                .body
                .trim()
                .lines()
                .next()
                .unwrap()
                .chars()
                .take(55)
                .collect::<String>();
            if tx.execute(
                "UPDATE clips SET title=? WHERE id=? AND id IN (SELECT clip FROM automatic_titles)",
                params![line, id],
            )? > 0
            {
                title = Some(line);
            }
        }
        tx.commit()?;
        Ok(title)
    }
    pub fn create_note(&mut self, text: &str) -> Result<Entry> {
        self.create_note_named(text, "")
    }
    pub fn create_note_named(&mut self, text: &str, name: &str) -> Result<Entry> {
        ensure!(!text.trim().is_empty(), "متن خالی است");
        let title = text
            .trim()
            .lines()
            .next()
            .unwrap_or_default()
            .chars()
            .take(55)
            .collect::<String>();
        ensure!(!title.is_empty(), "متن خالی است");
        let tx = self.0.transaction()?;
        tx.execute(
            "INSERT INTO clips(path,title,lang,duration) VALUES('',?,'fa',0)",
            [if name.is_empty() {
                title
            } else {
                name.to_owned()
            }],
        )?;
        let id = tx.last_insert_rowid();
        if name.is_empty() {
            tx.execute("INSERT INTO automatic_titles VALUES(?)", [id])?;
        }
        tx.execute("INSERT INTO documents VALUES(?,?,X'')", params![id, text])?;
        tx.commit()?;
        self.recent()?
            .into_iter()
            .find(|e| e.id == id)
            .context("برگه ذخیره نشد")
    }
    pub fn recent(&self) -> Result<Vec<Entry>> {
        let mut labels = self
            .0
            .prepare("SELECT clip,kind,value FROM labels ORDER BY value")?;
        let mut tags = std::collections::HashMap::<i64, Vec<String>>::new();
        let mut people = std::collections::HashMap::<i64, Vec<String>>::new();
        let mut rows = labels.query([])?;
        while let Some(row) = rows.next()? {
            let map = if row.get::<_, String>(1)? == "tag" {
                &mut tags
            } else {
                &mut people
            };
            map.entry(row.get(0)?).or_default().push(row.get(2)?);
        }
        let mut stmt = self
            .0
            .prepare("SELECT id,path,title,lang,duration,clip IS NOT NULL,coalesce(pinned,0),coalesce(archived,0)
                FROM clips LEFT JOIN recordings ON clip=id
                WHERE EXISTS(SELECT 1 FROM words WHERE words.clip=clips.id) OR EXISTS(SELECT 1 FROM documents d WHERE d.clip=clips.id AND length(trim(d.body))>0) ORDER BY id DESC")?;
        Ok(stmt
            .query_map([], |r| {
                Ok(Entry {
                    id: r.get(0)?,
                    path: PathBuf::from(r.get::<_, String>(1)?),
                    title: r.get(2)?,
                    language: r.get(3)?,
                    duration: r.get(4)?,
                    tags: tags.remove(&r.get::<_, i64>(0)?).unwrap_or_default(),
                    people: people.remove(&r.get::<_, i64>(0)?).unwrap_or_default(),
                    recording: r.get(5)?,
                    pinned: r.get(6)?,
                    archived: r.get(7)?,
                })
            })?
            .collect::<rusqlite::Result<_>>()?)
    }
    pub fn load(&self, entry: &Entry) -> Result<Transcript> {
        let mut stmt = self
            .0
            .prepare("SELECT start,stop,token,joined FROM words WHERE clip=? ORDER BY n")?;
        let words = stmt
            .query_map([entry.id], |r| {
                Ok(Word {
                    start: r.get(0)?,
                    end: r.get(1)?,
                    text: r.get(2)?,
                    join: r.get(3)?,
                })
            })?
            .collect::<rusqlite::Result<_>>()?;
        Ok(Transcript {
            language: entry.language.clone(),
            duration: entry.duration,
            words,
        })
    }
    pub fn save(&mut self, path: &Path, t: &Transcript) -> Result<Entry> {
        self.store(path, t, false)
    }
    pub fn save_recording(&mut self, path: &Path, t: &Transcript) -> Result<Entry> {
        self.store(path, t, true)
    }
    fn store(&mut self, path: &Path, t: &Transcript, owned: bool) -> Result<Entry> {
        ensure!(
            t.words.iter().any(|w| !w.text.trim().is_empty()),
            "No words to save"
        );
        let name = path
            .file_stem()
            .and_then(|v| v.to_str())
            .unwrap_or("Recording");
        let fallback = if owned {
            self.0.query_row(
                "SELECT strftime('ضبط · %Y-%m-%d %H:%M', 'now','localtime')",
                [],
                |r| r.get::<_, String>(0),
            )?
        } else {
            name.to_string()
        };
        let title = title::suggest(&t.text(), &fallback);
        let tx = self.0.transaction()?;
        tx.execute(
            "INSERT INTO clips(path,title,lang,duration) VALUES(?,?,?,?)",
            params![
                path.to_str().context("Unsupported file path")?,
                title,
                t.language,
                t.duration
            ],
        )?;
        let id = tx.last_insert_rowid();
        {
            let mut stmt = tx.prepare("INSERT INTO words VALUES(?,?,?,?,?,?)")?;
            for (n, w) in t.words.iter().enumerate() {
                stmt.execute(params![id, n, w.start, w.end, w.text, w.join])?;
            }
        }
        if owned {
            ensure!(
                tx.execute(
                    "DELETE FROM pending WHERE path=?",
                    [path.to_str().context("Unsupported path")?]
                )? == 1,
                "Recording was not registered by this app"
            );
            tx.execute(
                "INSERT INTO recordings(clip,bytes) VALUES(?,?)",
                params![id, path.metadata()?.len()],
            )?;
        }
        tx.commit()?;
        Ok(Entry {
            id,
            title,
            path: path.into(),
            language: t.language.clone(),
            duration: t.duration,
            tags: vec![],
            people: vec![],
            recording: owned,
            pinned: false,
            archived: false,
        })
    }
}
#[test]
fn round_trip() {
    let mut db = Library::open(Path::new(":memory:")).unwrap();
    let t = Transcript {
        language: "fa".into(),
        duration: 2.,
        words: vec![Word {
            start: 0.1,
            end: 1.9,
            text: "می‌روم".into(),
            join: false,
        }],
    };
    let e = db.save(Path::new("lecture.wav"), &t).unwrap();
    assert_eq!(e.title, "lecture");
    assert_eq!(db.load(&db.recent().unwrap()[0]).unwrap().words, t.words);
    let mut doc = db.document(e.id, &t).unwrap();
    doc.replace("امروز می‌روم".into());
    db.write_document(e.id, &doc).unwrap();
    let edited = db.document(e.id, &t).unwrap();
    assert_eq!(edited.word_at(6), Some(0));
    assert!(e.markdown(&edited.body).contains("امروز می‌روم"));
    assert_eq!(db.load(&e).unwrap().words, t.words);
    db.remember("source", "helium").unwrap();
    assert_eq!(db.preference("source").unwrap().as_deref(), Some("helium"));
}

impl Entry {
    pub fn matches_tag(&self, tag: &str) -> bool {
        self.tags
            .iter()
            .any(|v| v == tag || v.strip_prefix(tag).is_some_and(|s| s.starts_with('/')))
    }
    pub fn markdown(&self, body: &str) -> String {
        let mut md = String::from("---\n");
        if !self.tags.is_empty() {
            md.push_str("tags:\n");
            for tag in &self.tags {
                md.push_str(&format!("  - '{tag}'\n"));
            }
        }
        if !self.people.is_empty() {
            md.push_str("people:\n");
            for person in &self.people {
                md.push_str(&format!("  - '[[{}]]'\n", person.replace('\'', "''")));
            }
        }
        md.push_str(&format!(
            "language: {}\n---\n\n# {}\n\n",
            self.language,
            self.title.replace(['\n', '\r'], " ")
        ));
        md.push_str(body);
        md.push('\n');
        md
    }
}
impl Library {
    /// Rename only the sheet, leaving its labels and transcript untouched.
    pub fn rename(&mut self, id: i64, title: &str) -> Result<()> {
        let tx = self.0.transaction()?;
        Self::update_title(&tx, id, title)?;
        tx.commit()?;
        Ok(())
    }
    fn update_title(tx: &rusqlite::Transaction<'_>, id: i64, title: &str) -> Result<()> {
        let title = title.trim();
        ensure!(
            !title.is_empty() && !title.contains(['\n', '\r']),
            "عنوان را وارد کنید."
        );
        tx.execute("DELETE FROM automatic_titles WHERE clip=?", [id])?;
        tx.execute("UPDATE clips SET title=? WHERE id=?", params![title, id])?;
        Ok(())
    }
    pub fn edit(&mut self, id: i64, title: &str, tags: &str, people: &str) -> Result<()> {
        let tx = self.0.transaction()?;
        Self::update_title(&tx, id, title)?;
        tx.execute("DELETE FROM labels WHERE clip=?", [id])?;
        for tag in tags.split(|c: char| c.is_whitespace() || [',', '،'].contains(&c)) {
            let name = tag.trim_start_matches('#').to_lowercase();
            if name.is_empty() {
                continue;
            }
            ensure!(
                name.split('/').all(|part| !part.is_empty()
                    && part
                        .chars()
                        .all(|c| c.is_alphanumeric() || ['-', '_', '\u{200c}'].contains(&c))),
                "نمونهٔ برچسب: #درس/هفته-اول"
            );
            tx.execute(
                "INSERT OR IGNORE INTO labels VALUES(?,'tag',?)",
                params![id, name],
            )?;
        }
        for person in people
            .split([',', '،'])
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            ensure!(
                !person.contains(['[', ']', '\n', '\r', '|']),
                "برای هر نفر یک نام ساده بنویسید."
            );
            tx.execute(
                "INSERT OR IGNORE INTO labels VALUES(?,'person',?)",
                params![id, person],
            )?;
        }
        tx.commit()?;
        Ok(())
    }
    pub fn pin(&self, id: i64, keep: bool) -> Result<()> {
        self.0.execute(
            "UPDATE recordings SET pinned=? WHERE clip=? AND archived=0",
            params![keep, id],
        )?;
        Ok(())
    }
    pub fn usage(&self) -> Result<u64> {
        Ok(self.0.query_row(
            "SELECT COALESCE(SUM(bytes),0) FROM recordings WHERE archived=0",
            [],
            |row| row.get(0),
        )?)
    }
    /// Only successful app captures explicitly registered as owned can be pruned.
    /// The newest recording, pinned clips and paths shared with imports are protected.
    pub fn enforce_cap(
        &self,
        directory: &Path,
        mut trash: impl FnMut(&Path) -> Result<()>,
    ) -> Result<u64> {
        let mut used = self.usage()?;
        let Some(cap) = self
            .preference("limit")?
            .and_then(|v| v.parse::<u64>().ok())
            .filter(|v| *v > 0)
        else {
            return Ok(used);
        };
        if used <= cap {
            return Ok(used);
        }
        let root = directory.canonicalize()?;
        let mut stmt = self.0.prepare(
            "SELECT clip,path,bytes FROM recordings JOIN clips c ON c.id=clip
            WHERE archived=0 AND pinned=0 AND clip<>(SELECT MAX(clip) FROM recordings)
            AND NOT EXISTS(SELECT 1 FROM clips x WHERE x.path=c.path AND x.id<>c.id) ORDER BY clip",
        )?;
        let items = stmt
            .query_map([], |r| {
                Ok((
                    r.get::<_, i64>(0)?,
                    PathBuf::from(r.get::<_, String>(1)?),
                    r.get::<_, u64>(2)?,
                ))
            })?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        for (id, file, bytes) in items {
            if used <= cap {
                break;
            }
            if file.parent() != Some(root.as_path())
                || file.extension().is_none_or(|x| x != "wav")
                || !file
                    .file_stem()
                    .and_then(|s| s.to_str())
                    .and_then(|s| s.strip_prefix("Recording-"))
                    .is_some_and(|v| v.parse::<u128>().is_ok())
            {
                continue;
            }
            let Ok(meta) = file.symlink_metadata() else {
                continue;
            };
            if !meta.is_file() || meta.len() != bytes {
                continue;
            }
            trash(&file)?;
            self.0
                .execute("UPDATE recordings SET archived=1 WHERE clip=?", [id])?;
            used = used.saturating_sub(bytes);
        }
        Ok(used)
    }
}

#[test]
fn organization_and_cleanup() {
    let root = std::env::temp_dir().join(format!("bobnevis-test-{}", std::process::id()));
    std::fs::create_dir(&root).unwrap();
    let root = root.canonicalize().unwrap();
    let mut db = Library::open(Path::new(":memory:")).unwrap();
    let mut t = Transcript {
        language: "en".into(),
        duration: 3.,
        words: vec![],
    };
    assert!(db.save(Path::new("empty.wav"), &t).is_err());
    t.words.push(Word {
        start: 0.,
        end: 2.,
        text: "Test".into(),
        join: false,
    });
    for n in 1..=5 {
        let p = root.join(format!("Recording-{n}.wav"));
        std::fs::write(&p, [0; 10]).unwrap();
        if n == 1 {
            db.save(&p, &t).unwrap();
        } else {
            assert!(db.save_recording(&p, &t).is_err());
            db.begin_capture(&p).unwrap();
            assert_eq!(db.pending().unwrap(), vec![p.clone()]);
            db.save_recording(&p, &t).unwrap();
            assert!(db.pending().unwrap().is_empty());
        }
    }
    db.save(&root.join("Recording-4.wav"), &t).unwrap();
    db.edit(
        3,
        "Hydrology",
        "#Class/Water #class/water #exam",
        "Kim, Lee",
    )
    .unwrap();
    assert!(db.edit(3, "Other", "#a//b", "").is_err());
    db.pin(2, true).unwrap();
    assert_eq!(db.enforce_cap(&root, |_| panic!()).unwrap(), 40);
    db.remember("limit", "1").unwrap();
    let mut actions = vec![];
    assert_eq!(
        db.enforce_cap(&root, |f| {
            actions.push(f.to_owned());
            Ok(())
        })
        .unwrap(),
        30
    );
    assert_eq!(actions, vec![root.join("Recording-3.wav")]);
    let e = db
        .recent()
        .unwrap()
        .into_iter()
        .find(|e| e.id == 3)
        .unwrap();
    assert!(e.archived && e.matches_tag("class") && !e.matches_tag("cl"));
    assert_eq!(e.tags.len(), 2);
    let md = e.markdown(&db.document(e.id, &db.load(&e).unwrap()).unwrap().body);
    assert!(
        md.contains("# Hydrology")
            && md.contains("'class/water'")
            && md.contains("[[Kim]]")
            && md.ends_with("Test\n")
    );
    std::fs::remove_dir_all(&root).unwrap();
}

#[test]
fn edits_and_notes_are_separate_from_asr() -> Result<()> {
    let mut db = Library::open(Path::new(":memory:"))?;
    assert!(db.create_note("  ").is_err());
    let note = db.create_note("یادداشت")?;
    let t = db.load(&note)?;
    let mut d = db.document(note.id, &t)?;
    d.replace("متن ویرایش شده".into());
    db.write_document(note.id, &d)?;
    assert!(
        note.markdown(&db.document(note.id, &t)?.body)
            .contains("متن ویرایش شده")
    );
    assert_eq!(db.recent()?[0].title, d.body);
    db.edit(note.id, "عنوان دستی", "", "")?;
    d.replace("متن تازه".into());
    db.write_document(note.id, &d)?;
    assert_eq!(db.recent()?[0].title, "عنوان دستی");
    d.replace(String::new());
    db.write_document(note.id, &d)?;
    assert!(db.recent()?.is_empty());
    Ok(())
}

#[test]
fn explicit_sheet_title_wins() -> Result<()> {
    let mut db = Library::open(Path::new(":memory:"))?;
    assert!(db.create_note_named("   ", "کلاس").is_err());
    assert!(db.recent()?.is_empty());
    let note = db.create_note_named("یک", "کلاس")?;
    let mut d = db.document(note.id, &db.load(&note)?)?;
    d.replace("یک یادداشت دربارهٔ کلاس".into());
    db.write_document(note.id, &d)?;
    assert_eq!(db.recent()?[0].title, "کلاس");
    Ok(())
}

#[test]
fn inline_rename_preserves_labels_and_does_not_follow_the_body() -> Result<()> {
    let mut db = Library::open(Path::new(":memory:"))?;
    let note = db.create_note("A")?;
    db.edit(note.id, "A", "#class/math #class/physics", "Sara")?;
    db.rename(note.id, "۵ دی ۱۴۰۵")?;
    assert!(db.rename(note.id, "  ").is_err());
    let mut d = db.document(note.id, &db.load(&note)?)?;
    d.replace("B".into());
    assert_eq!(db.write_document(note.id, &d)?, None);
    let entry = &db.recent()?[0];
    assert_eq!(entry.title, "۵ دی ۱۴۰۵");
    assert_eq!(entry.tags, ["class/math", "class/physics"]);
    assert_eq!(entry.people, ["Sara"]);
    assert!(entry.markdown(&d.body).contains("# ۵ دی ۱۴۰۵"));
    Ok(())
}

#[test]
fn dictations_default_to_local_history_and_stay_out_of_sheets() -> Result<()> {
    let path = std::env::temp_dir().join(format!("bobnevis-history-{}.sqlite", std::process::id()));
    let db = Library::open(&path)?;
    assert!(db.keep_dictations()?);
    db.save_dictation("first")?;
    db.save_dictation("  ")?;
    db.save_dictation("second")?;
    db.remember("history", "off")?;
    drop(db);
    let db = Library::open(&path)?;
    db.save_dictation("skipped")?;
    let rows = db.dictations(0)?;
    assert_eq!(rows.len(), 2);
    assert_eq!(rows[0].2, "second");
    assert_eq!(db.dictations(1)?[0].2, "first");
    db.remove_dictation(rows[0].0)?;
    assert_eq!(db.dictations(0)?.len(), 1);
    assert!(db.recent()?.is_empty());
    drop(db);
    std::fs::remove_file(path)?;
    Ok(())
}
