use crate::document::Document;
use crate::{Transcript, Word, title};
use anyhow::{Context, Result, ensure};
use rusqlite::{Connection, OptionalExtension, params};
use std::path::{Path, PathBuf};

pub struct Library(pub(crate) Connection);

#[derive(Debug)]
pub struct Recovery {
    pub id: i64,
    pub path: PathBuf,
    pub title: String,
    pub sheet: Option<i64>,
    pub created: String,
    pub failed: bool,
    pub duration: Option<f64>,
}
#[derive(Clone, Debug)]
pub struct Entry {
    pub sheet: i64,
    pub created: String,
    pub modified: i64,
    pub age: i64,
    pub excerpt: String,
    pub id: i64,
    pub path: PathBuf,
    pub title: String,
    pub language: String,
    pub duration: f64,
    pub tags: Vec<String>,
    pub people: Vec<String>,
    pub recording: bool,
    pub recording_name: Option<String>,
    pub pinned: bool,
    pub archived: bool,
}
impl Library {
    pub fn open(path: &Path) -> Result<Self> {
        let db = Connection::open(path)?;
        db.execute_batch("PRAGMA foreign_keys=ON;
            CREATE TABLE IF NOT EXISTS clips(id INTEGER PRIMARY KEY, path TEXT NOT NULL, title TEXT NOT NULL, lang TEXT NOT NULL, duration REAL NOT NULL, created INTEGER DEFAULT(unixepoch()));
            CREATE TABLE IF NOT EXISTS sections(part INTEGER PRIMARY KEY REFERENCES clips ON DELETE CASCADE,sheet INTEGER NOT NULL REFERENCES clips ON DELETE CASCADE);
            CREATE INDEX IF NOT EXISTS section_sheet ON sections(sheet);
            CREATE TABLE IF NOT EXISTS words(clip INTEGER REFERENCES clips ON DELETE CASCADE,n INTEGER,start REAL,stop REAL,token TEXT,joined INTEGER,PRIMARY KEY(clip,n)) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS labels(clip INTEGER REFERENCES clips ON DELETE CASCADE,kind TEXT,value TEXT,PRIMARY KEY(clip,kind,value)) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS recordings(clip INTEGER PRIMARY KEY REFERENCES clips ON DELETE CASCADE, bytes INTEGER, pinned INTEGER DEFAULT 0, archived INTEGER DEFAULT 0);
            CREATE TABLE IF NOT EXISTS documents(clip INTEGER PRIMARY KEY REFERENCES clips ON DELETE CASCADE,body TEXT NOT NULL,spans BLOB NOT NULL);
            CREATE TABLE IF NOT EXISTS activity(clip INTEGER PRIMARY KEY REFERENCES clips ON DELETE CASCADE, at INTEGER);
            CREATE TRIGGER IF NOT EXISTS edited_document AFTER INSERT ON documents BEGIN
                INSERT OR REPLACE INTO activity(clip,at) VALUES(new.clip,unixepoch());
            END;
            CREATE TRIGGER IF NOT EXISTS renamed_note AFTER UPDATE OF title ON clips WHEN old.title IS NOT new.title BEGIN
                INSERT OR REPLACE INTO activity(clip,at) VALUES(new.id,unixepoch());
            END;
            CREATE TABLE IF NOT EXISTS automatic_titles(clip INTEGER PRIMARY KEY REFERENCES clips ON DELETE CASCADE);
            CREATE TABLE IF NOT EXISTS declined_tags(sheet INTEGER REFERENCES clips ON DELETE CASCADE, tag TEXT NOT NULL, PRIMARY KEY(sheet,tag)) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS pending(path TEXT PRIMARY KEY);
            CREATE TABLE IF NOT EXISTS recording_names(clip INTEGER PRIMARY KEY REFERENCES recordings(clip) ON DELETE CASCADE,name TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS capture_tags(path TEXT REFERENCES pending ON DELETE CASCADE,value TEXT,PRIMARY KEY(path,value)) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS capture_jobs(path TEXT PRIMARY KEY REFERENCES pending ON DELETE CASCADE,sheet INTEGER REFERENCES clips ON DELETE SET NULL,title TEXT,owner INTEGER,failed INTEGER DEFAULT 0);
            CREATE TABLE IF NOT EXISTS dictations(id INTEGER PRIMARY KEY, created INTEGER NOT NULL DEFAULT(unixepoch()), body TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS dictation_apps(id INTEGER PRIMARY KEY REFERENCES dictations ON DELETE CASCADE, name TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS preferences(key TEXT PRIMARY KEY,value TEXT NOT NULL);")?;
        Self::prepare_people(&db)?;
        Ok(Self(db))
    }
    /// Compare only on the same connection. SQLite's data_version covers
    /// other writers, while total_changes covers our own commits.
    pub fn revision(&self) -> Result<(u64, i64)> {
        let version = self
            .0
            .query_row("PRAGMA data_version", [], |row| row.get(0))?;
        Ok((self.0.total_changes(), version))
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
        self.save_voice(text, "")
    }
    pub fn save_voice(&self, text: &str, app: &str) -> Result<()> {
        if !text.trim().is_empty() && self.keep_dictations()? {
            self.0
                .execute("INSERT INTO dictations(body) VALUES(?)", [text])?;
            if !app.is_empty() {
                self.0.execute(
                    "INSERT INTO dictation_apps(id,name) VALUES(last_insert_rowid(),?)",
                    [app],
                )?;
            }
        }
        Ok(())
    }
    pub fn dictations(&self, offset: usize) -> Result<Vec<(i64, String, String)>> {
        let mut stmt=self.0.prepare("SELECT id,strftime('%Y-%m-%d   %H:%M',created,'unixepoch','localtime') || COALESCE('   ·   ' || name,''),body FROM dictations LEFT JOIN dictation_apps USING(id) ORDER BY id DESC LIMIT 31 OFFSET ?")?;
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
    pub fn register_capture(&self, path: &Path, sheet: Option<i64>, title: &str) -> Result<()> {
        let tx = self.0.unchecked_transaction()?;
        self.begin_capture(path)?;
        tx.execute(
            "INSERT INTO capture_jobs(path,sheet,title,owner) VALUES(?,?,?,?)",
            params![path.to_str(), sheet, title, std::process::id()],
        )?;
        tx.commit()?;
        Ok(())
    }
    // A blank recording may acquire a title, tags or its first written note
    // while the recorder is still writing. Keep recovery on the same target.
    pub fn update_capture(
        &self,
        path: &Path,
        sheet: Option<i64>,
        title: &str,
        tags: &[String],
    ) -> Result<()> {
        let tx = self.0.unchecked_transaction()?;
        ensure!(tx.execute("UPDATE capture_jobs SET sheet=?, title=? WHERE path=? AND owner=? AND (sheet IS NULL OR sheet=?)",
            params![sheet,title,path.to_str(),std::process::id(),sheet])? == 1, "Recording target changed");
        tx.execute("DELETE FROM capture_tags WHERE path=?", [path.to_str()])?;
        if sheet.is_none() {
            for tag in tags {
                tx.execute(
                    "INSERT INTO capture_tags VALUES(?,?)",
                    params![path.to_str(), tag],
                )?;
            }
        }
        tx.commit()?;
        Ok(())
    }
    pub fn capture_info(&self, path: &Path) -> Result<Option<(Option<i64>, String, u32, bool)>> {
        Ok(self
            .0
            .query_row(
                "SELECT sheet,title,owner,failed FROM capture_jobs WHERE path=?",
                [path.to_str()],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
            )
            .optional()?)
    }
    pub fn claim_capture(&self, path: &Path, pid: u32) -> Result<bool> {
        Ok(self.0.execute(
            "UPDATE capture_jobs SET owner=?,failed=0 WHERE path=? AND owner=?",
            params![std::process::id(), path.to_str(), pid],
        )? == 1)
    }
    pub fn failed_capture(&self, path: &Path) -> Result<()> {
        self.0.execute(
            "UPDATE capture_jobs SET failed=1 WHERE path=? AND owner=?",
            params![path.to_str(), std::process::id()],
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
    // Pending is a crash journal, not the user-facing recovery list. During
    // normal capture and automatic retries the journal must stay invisible.
    pub fn recoveries(&self) -> Result<Vec<Recovery>> {
        let mut stmt = self.0.prepare(
            "SELECT p.rowid,p.path,coalesce(j.title,''),j.sheet,j.failed,
             coalesce(strftime('%Y/%m/%d  %H:%M',cast(substr(p.path,-17,13) AS INTEGER)/1000,'unixepoch','localtime'),'')
             FROM pending p LEFT JOIN capture_jobs j ON j.path=p.path
             WHERE (j.path IS NULL OR j.failed=1)
             AND NOT EXISTS (SELECT 1 FROM recordings r JOIN clips c ON r.clip=c.id WHERE c.path=p.path)
             ORDER BY p.rowid DESC")?;
        let mut rows = stmt
            .query_map([], |r| {
                Ok(Recovery {
                    id: r.get(0)?,
                    path: PathBuf::from(r.get::<_, String>(1)?),
                    title: r.get(2)?,
                    sheet: r.get(3)?,
                    failed: r.get::<_, Option<bool>>(4)?.unwrap_or(false),
                    created: r.get(5)?,
                    duration: None,
                })
            })?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        drop(stmt);
        for row in &mut rows {
            if row.path.symlink_metadata().is_ok_and(|m| m.is_file()) {
                row.duration = crate::audio::duration(&row.path);
            }
        }
        Ok(rows)
    }

    pub fn edit_recovery(&self, path: &Path, sheet: Option<i64>, name: &str) -> Result<()> {
        let tx = self.0.unchecked_transaction()?;
        if let Some(id) = sheet {
            ensure!(tx.query_row("SELECT EXISTS(SELECT 1 FROM clips WHERE id=? AND id NOT IN(SELECT part FROM sections))",
                [id],|r|r.get::<_,bool>(0))?, "Sheet unavailable");
        }
        // Older recordings have a journal row but no job. Give them a real
        // destination. Never reassign an active recording or resurrect a clip.
        ensure!(
            tx.execute(
                "INSERT INTO capture_jobs(path,sheet,title,owner,failed)
            SELECT path,?1,?2,?3,1 FROM pending WHERE path=?4
              AND NOT EXISTS(SELECT 1 FROM recordings r JOIN clips c ON r.clip=c.id WHERE c.path=?4)
            ON CONFLICT(path) DO UPDATE SET sheet=excluded.sheet,title=excluded.title
            WHERE capture_jobs.failed=1",
                params![sheet, name.trim(), std::process::id(), path.to_str()]
            )? == 1,
            "Recording unavailable"
        );
        tx.commit()?;
        Ok(())
    }

    pub fn has_capture_for(&self, sheet: i64) -> Result<bool> {
        Ok(self.0.query_row(
            "SELECT EXISTS(SELECT 1 FROM capture_jobs WHERE sheet=?)",
            [sheet],
            |r| r.get(0),
        )?)
    }

    pub fn forget_pending(&self, path: &Path) -> Result<()> {
        self.0.execute(
            "DELETE FROM pending WHERE path=?",
            [path.to_str().context("Unsupported path")?],
        )?;
        Ok(())
    }
    /// Only read the indexes when opening a section menu, even for long recordings.
    pub fn section_features(&self, id: i64) -> Result<(bool, bool, bool)> {
        Ok(self.0.query_row(
            "SELECT EXISTS(SELECT 1 FROM words WHERE clip=?1),
                    EXISTS(SELECT 1 FROM speaker_words WHERE clip=?1),
                    EXISTS(SELECT 1 FROM documents WHERE clip=?1)",
            [id],
            |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
        )?)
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
    /// Search once per settled query on a read-only connection. Group results
    /// by sheet, but open the section containing the hit.
    pub fn search(
        path: &Path,
        query: &str,
    ) -> Result<std::collections::HashMap<i64, (i64, String)>> {
        let db = Connection::open_with_flags(path, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY)?;
        let mut stmt=db.prepare("SELECT coalesce(s.sheet,c.id), c.id, coalesce(root.title,c.title),
            coalesce(d.body,(SELECT group_concat(token,' ') FROM (SELECT token FROM words WHERE clip=c.id ORDER BY n)),'')
            FROM clips c LEFT JOIN sections s ON c.id=s.part LEFT JOIN clips root ON root.id=s.sheet LEFT JOIN documents d ON d.clip=c.id ORDER BY c.id")?;
        let mut rows = stmt.query([])?;
        let mut hits = std::collections::HashMap::new();
        let needle = fold(query);
        while let Some(row) = rows.next()? {
            let sheet: i64 = row.get(0)?;
            if hits.contains_key(&sheet) {
                continue;
            }
            let body: String = row.get(3)?;
            let excerpt = if let Some(at) = fold(&body).find(&needle) {
                let normalized = fold(&body);
                let before = normalized[..at].chars().count().saturating_sub(22);
                body.chars()
                    .skip(before)
                    .take(100)
                    .collect::<String>()
                    .replace(['\r', '\n'], " ")
            } else if fold(&row.get::<_, String>(2)?).contains(&needle) {
                String::new()
            } else {
                continue;
            };
            hits.insert(sheet, (row.get(1)?, excerpt));
        }
        Ok(hits)
    }
    pub fn recent(&self) -> Result<Vec<Entry>> {
        let mut labels = self
            .0
            .prepare("SELECT clip,kind,value FROM labels UNION SELECT coalesce(sheet,clip),'person',name FROM speakers JOIN contacts ON person=contacts.id LEFT JOIN sections ON part=clip ORDER BY value")?;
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
            .prepare("WITH latest AS (
                SELECT coalesce(s.sheet,c.id) AS sheet, max(coalesce(a.at,c.created)) AS changed
                FROM clips c LEFT JOIN sections s ON c.id=s.part LEFT JOIN activity a ON a.clip=c.id
                GROUP BY coalesce(s.sheet,c.id)
                ) SELECT c.id,c.path,coalesce(root.title,c.title),c.lang,c.duration,r.clip IS NOT NULL,coalesce(pinned,0),coalesce(archived,0),coalesce(s.sheet,c.id),strftime('%Y/%m/%d  %H:%M',c.created,'unixepoch','localtime'),
                latest.changed, CAST(julianday(date('now','localtime')) - julianday(date(latest.changed,'unixepoch','localtime')) AS INTEGER),
                CASE WHEN c.id=latest.sheet THEN coalesce((SELECT substr(body,1,100) FROM documents WHERE clip=c.id),
                  (SELECT group_concat(token,' ') FROM (SELECT token FROM words WHERE clip=c.id ORDER BY n LIMIT 20)), '') ELSE '' END, (SELECT name FROM recording_names WHERE clip=c.id)
                FROM clips c LEFT JOIN recordings r ON r.clip=c.id LEFT JOIN sections s ON s.part=c.id LEFT JOIN clips root ON root.id=s.sheet JOIN latest ON latest.sheet=coalesce(s.sheet,c.id)
                WHERE r.clip IS NOT NULL OR EXISTS(SELECT 1 FROM words WHERE words.clip=c.id) OR EXISTS(SELECT 1 FROM documents d WHERE d.clip=c.id AND length(trim(d.body))>0) OR EXISTS(SELECT 1 FROM sections WHERE sections.sheet=c.id) ORDER BY c.id DESC")?;
        Ok(stmt
            .query_map([], |r| {
                Ok(Entry {
                    sheet: r.get(8)?,
                    recording_name: r.get(13)?,
                    created: r.get(9)?,
                    modified: r.get(10)?,
                    age: r.get(11)?,
                    excerpt: r.get::<_, String>(12)?.replace(['\n', '\r'], " "),
                    id: r.get(0)?,
                    path: PathBuf::from(r.get::<_, String>(1)?),
                    title: r.get(2)?,
                    language: r.get(3)?,
                    duration: r.get(4)?,
                    tags: tags.get(&r.get::<_, i64>(8)?).cloned().unwrap_or_default(),
                    people: people
                        .get(&r.get::<_, i64>(8)?)
                        .cloned()
                        .unwrap_or_default(),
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
        self.store(path, t, false, None)
    }
    pub fn save_recording(&mut self, path: &Path, t: &Transcript) -> Result<Entry> {
        self.store(path, t, true, None)
    }
    pub fn store(
        &mut self,
        path: &Path,
        t: &Transcript,
        owned: bool,
        parent: Option<i64>,
    ) -> Result<Entry> {
        self.store_tracks(path, t, owned, parent, &[])
    }
    pub fn store_tracks(
        &mut self,
        path: &Path,
        t: &Transcript,
        owned: bool,
        parent: Option<i64>,
        slots: &[i64],
    ) -> Result<Entry> {
        self.store_audio(path, t, owned, parent, slots, false)
    }
    /// The desktop shows a usable transcript before the idle worker names it.
    pub fn store_deferred(
        &mut self,
        path: &Path,
        t: &Transcript,
        owned: bool,
        parent: Option<i64>,
        slots: &[i64],
    ) -> Result<Entry> {
        self.store_audio(path, t, owned, parent, slots, true)
    }
    fn store_audio(
        &mut self,
        path: &Path,
        t: &Transcript,
        owned: bool,
        parent: Option<i64>,
        slots: &[i64],
        defer_title: bool,
    ) -> Result<Entry> {
        ensure!(
            t.words.iter().any(|w| !w.text.trim().is_empty())
                || (owned && defer_title && t.words.is_empty() && t.duration.is_finite() && t.duration > 0.),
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
        // A new section inherits its sheet's title. Avoid loading the model for it.
        let title = if parent.is_none() && !defer_title {
            title::suggest(&t.text(), &fallback)
        } else {
            fallback
        };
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
        if defer_title && parent.is_none() && !t.words.is_empty() {
            tx.execute("INSERT INTO automatic_titles VALUES(?)", [id])?;
        }
        {
            let mut stmt = tx.prepare("INSERT INTO words VALUES(?,?,?,?,?,?)")?;
            for (n, w) in t.words.iter().enumerate() {
                stmt.execute(params![id, n, w.start, w.end, w.text, w.join])?;
            }
        }
        if !slots.is_empty() {
            ensure!(slots.len() == t.words.len(), "Incomplete track labels");
            for (slot, label) in [
                (1, "صدای سیستم"),
                (2, "میکروفون"),
                (3, "صدای سیستم · هم‌زمان"),
                (4, "میکروفون · هم‌زمان"),
            ] {
                if slots.contains(&slot) {
                    tx.execute(
                        "INSERT INTO speakers(clip,slot,alias) VALUES(?,?,?)",
                        params![id, slot, label],
                    )?;
                }
            }
            let mut add = tx.prepare("INSERT INTO speaker_words VALUES(?,?,?)")?;
            for (n, slot) in slots.iter().enumerate() {
                add.execute(params![id, n, slot])?;
            }
        }
        if let Some(parent) = parent {
            ensure!(tx.query_row("SELECT EXISTS(SELECT 1 FROM clips WHERE id=? AND id NOT IN(SELECT part FROM sections))",[parent],|r|r.get::<_,bool>(0))?,"Invalid sheet");
            tx.execute(
                "INSERT INTO sections(part,sheet) VALUES(?,?)",
                params![id, parent],
            )?;
        }
        let mut saved_tags = vec![];
        let recording_name = if owned && parent.is_some() {
            tx.query_row(
                "SELECT title FROM capture_jobs WHERE path=? AND trim(title)<>''",
                [path.to_str()],
                |row| row.get::<_, String>(0),
            )
            .optional()?
        } else {
            None
        };
        if owned {
            if parent.is_none() {
                let mut stmt =
                    tx.prepare("SELECT value FROM capture_tags WHERE path=? ORDER BY value")?;
                saved_tags = stmt
                    .query_map([path.to_str()], |row| row.get::<_, String>(0))?
                    .collect::<rusqlite::Result<Vec<_>>>()?;
                for tag in &saved_tags {
                    tx.execute("INSERT INTO labels VALUES(?,'tag',?)", params![id, tag])?;
                }
            }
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
            if let Some(name) = recording_name {
                tx.execute(
                    "INSERT INTO recording_names(clip,name) VALUES(?,?)",
                    params![id, name],
                )?;
            }
        }
        tx.commit()?;
        if parent.is_some() {
            return self
                .recent()?
                .into_iter()
                .find(|e| e.id == id)
                .context("Missing section");
        }
        Ok(Entry {
            modified:0,age:0,excerpt:t.text().chars().take(100).collect(),
            sheet:id,created:self.0.query_row("SELECT strftime('%Y/%m/%d  %H:%M',created,'unixepoch','localtime') FROM clips WHERE id=?",[id],|r|r.get(0))?,
            id,
            title,
            path: path.into(),
            language: t.language.clone(),
            duration: t.duration,
            tags: saved_tags,
            people: vec![],
            recording: owned,
            recording_name:None,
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
    assert_eq!(db.section_features(e.id).unwrap(), (true, false, false));
    assert_eq!(db.load(&db.recent().unwrap()[0]).unwrap().words, t.words);
    let mut doc = db.document(e.id, &t).unwrap();
    doc.replace("امروز می‌روم".into());
    db.write_document(e.id, &doc).unwrap();
    let edited = db.document(e.id, &t).unwrap();
    assert_eq!(edited.word_at(6), Some(0));
    assert_eq!(db.section_features(e.id).unwrap(), (true, false, true));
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
    /// A draft may have gained its first typed note while its first file
    /// was being decoded. Only attach a newly stored, standalone transcript.
    pub fn attach_transcript(&self, part: i64, sheet: i64) -> Result<()> {
        ensure!(
            self.0.execute(
                "INSERT INTO sections(part,sheet) SELECT ?1,?2 WHERE ?1<>?2
             AND (EXISTS (SELECT 1 FROM words WHERE clip=?1) OR EXISTS (SELECT 1 FROM recordings WHERE clip=?1))
             AND EXISTS (SELECT 1 FROM clips WHERE id=?2)
             AND NOT EXISTS (SELECT 1 FROM sections WHERE part IN (?1,?2) OR sheet=?1)",
                params![part, sheet],
            )? == 1,
            "Invalid transcript destination"
        );
        self.0.execute("DELETE FROM automatic_titles WHERE clip=?", [part])?;
        Ok(())
    }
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
    #[cfg(test)]
    fn edit(&mut self, id: i64, title: &str, tags: &str, people: &str) -> Result<()> {
        self.set_tags(id, tags)?;
        self.rename(id, title)?;
        for (i, p) in people
            .split(',')
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .enumerate()
        {
            self.assign(id, -1 - i as i64, p, false)?;
        }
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
fn recording_target_survives_browsing_and_recovery() -> Result<()> {
    let path = std::env::temp_dir().join(format!("bobnevis-target-{}.wav", std::process::id()));
    let file = std::fs::File::create_new(&path)?;
    let mut db = Library::open(Path::new(":memory:"))?;
    db.register_capture(&path, None, "Draft")?;
    db.update_capture(
        &path,
        None,
        "Lecture",
        &["class/math".into(), "exam".into()],
    )?;
    db.update_capture(&path, None, "Lecture", &["class/math".into()])?;
    let unrelated = db.create_note("Elsewhere")?;
    db.failed_capture(&path)?;
    assert_eq!(db.capture_info(&path)?.unwrap().1, "Lecture");
    let t = Transcript {
        language: "en".into(),
        duration: 1.,
        words: vec![Word {
            start: 0.,
            end: 1.,
            text: "Example".into(),
            join: false,
        }],
    };
    let recorded = db.store_tracks(&path, &t, true, None, &[])?;
    assert_eq!(recorded.tags, ["class/math"]);
    assert!(
        db.recent()?
            .iter()
            .find(|e| e.id == unrelated.id)
            .unwrap()
            .tags
            .is_empty()
    );
    assert!(db.pending()?.is_empty());
    db.register_capture(&path, None, "New")?;
    let note = db.create_note("A note made during capture")?;
    db.update_capture(&path, Some(note.id), "New", &[])?;
    assert!(
        db.update_capture(&path, Some(unrelated.id), "Elsewhere", &[])
            .is_err()
    );
    assert_eq!(db.capture_info(&path)?.unwrap().0, Some(note.id));
    db.forget_pending(&path)?;
    drop(file);
    std::fs::remove_file(path)?;
    Ok(())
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
fn revision_survives_reads_but_changes_on_local_and_external_edits() -> Result<()> {
    let path = std::env::temp_dir().join(format!("bobnevis-revision-{}.sqlite", std::process::id()));
    let mut db = Library::open(&path)?;
    let mut other = Library::open(&path)?;
    let note = db.create_note("Draft")?;
    let initial = db.revision()?;
    db.load(&note)?;
    assert_eq!(initial, db.revision()?);
    db.rename(note.id, "Edited")?;
    let local = db.revision()?;
    assert_ne!(initial, local);
    other.rename(note.id, "External")?;
    assert_ne!(local, db.revision()?);
    drop(other);
    drop(db);
    std::fs::remove_file(path)?;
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

impl Entry {
    pub fn source(&self) -> String {
        if let Some(name) = &self.recording_name {
            name.clone()
        } else if self.recording {
            "ضبط زنده".into()
        } else if self.path.as_os_str().is_empty() {
            "یادداشت".into()
        } else {
            self.path
                .file_name()
                .unwrap_or_default()
                .to_string_lossy()
                .into_owned()
        }
    }
}
impl Library {
    pub fn pending_audio_titles(&self) -> Result<Vec<i64>> {
        Ok(self.0.prepare(
            "SELECT clip FROM automatic_titles JOIN clips ON id=clip
             WHERE path<>'' AND clip NOT IN (SELECT part FROM sections) ORDER BY clip DESC"
        )?.query_map([], |r| r.get(0))?.collect::<rusqlite::Result<_>>()?)
    }

    /// The marker is removed by a manual rename, including one made while
    /// suggestions were being computed. Notes keep their first-line behavior.
    pub fn finish_audio_title(&mut self, sheet: i64, title: Option<&str>) -> Result<bool> {
        let tx = self.0.transaction()?;
        let pending = tx.execute(
            "DELETE FROM automatic_titles WHERE clip=? AND clip IN
             (SELECT id FROM clips WHERE path<>'' AND id NOT IN (SELECT part FROM sections))",
            [sheet],
        )? == 1;
        if pending && let Some(title) = title {
            Self::update_title(&tx, sheet, title)?;
        }
        tx.commit()?;
        Ok(pending && title.is_some())
    }

    pub fn decline_tag(&self, sheet: i64, tag: &str) -> Result<()> {
        self.0.execute("INSERT OR IGNORE INTO declined_tags VALUES(?,?)", params![sheet,tag])?;
        Ok(())
    }

    /// Run off the UI thread. Only read the current sheet in full. Reuse the
    /// sidebar excerpts for a bounded estimate of common words in this library.
    pub fn sheet_suggestions(path: &Path, sheet: i64) -> Result<title::Suggestions> {
        let db = Self(Connection::open_with_flags(
            path,
            rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY,
        )?);
        let entries = db.recent()?;
        let text = db.sheet_text_from(sheet, &entries)?;
        let mut frequencies = title::Frequencies::default();
        for entry in entries
            .iter()
            .filter(|e| e.sheet == e.id && e.id != sheet && !e.excerpt.is_empty())
            .take(100)
        {
            frequencies.observe(&entry.excerpt);
        }
        frequencies.observe(&text);
        let mut suggestions = frequencies.suggest(&text);
        let declined = db.0.prepare("SELECT tag FROM declined_tags WHERE sheet=?")?
            .query_map([sheet], |row| row.get::<_, String>(0))?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        suggestions.tags = crate::people::tags(&suggestions.tags.join(" "))?;
        suggestions.tags.retain(|tag| !declined.contains(tag));
        Ok(suggestions)
    }

    pub fn sheet_text(&self, sheet: i64) -> Result<String> {
        self.sheet_text_from(sheet, &self.recent()?)
    }
    fn sheet_text_from(&self, sheet: i64, entries: &[Entry]) -> Result<String> {
        let mut pieces = Vec::new();
        for entry in entries.iter().rev().filter(|e| e.sheet == sheet) {
            let t = self.load(entry)?;
            let doc = self.document(entry.id, &t)?;
            if !doc.body.trim().is_empty() {
                pieces.push(doc.body)
            }
        }
        ensure!(!pieces.is_empty(), "متنی برای کپی وجود ندارد.");
        Ok(pieces.join("\n\n"))
    }
    pub fn sheet_markdown(&self, sheet: i64) -> Result<String> {
        let entries = self.recent()?;
        let sections = entries
            .iter()
            .rev()
            .filter(|e| e.sheet == sheet)
            .collect::<Vec<_>>();
        let first = sections.first().context("Sheet not found")?;
        let mut body = String::new();
        let contacts = self.contacts()?;
        for entry in &sections {
            if sections.len() > 1 {
                body.push_str(&format!(
                    "## {} · {}\n\n",
                    entry.source().replace(['\n', '\r'], " "),
                    entry.created
                ));
            }
            let t = self.load(entry)?;
            let doc = self.document(entry.id, &t)?;
            let speakers = self.speakers(entry.id, &contacts)?;
            for speaker in &speakers {
                if speaker.name.is_empty() {
                    continue;
                }
                let tag = speaker
                    .person
                    .and_then(|id| contacts.iter().find(|p| p.id == id))
                    .map(|p| p.tag.as_str())
                    .unwrap_or("");
                body.push_str(&format!("- {} {}\n", speaker.name, tag));
            }
            if !speakers.is_empty() {
                body.push('\n');
            }
            body.push_str(&doc.body);
            body.push_str("\n\n");
        }
        Ok(first.markdown(body.trim_end()))
    }
}
#[test]
fn attach_transcript_to_a_note_created_during_import() -> Result<()> {
    let mut db = Library::open(Path::new(":memory:"))?;
    let root = db.create_note_named("First note", "Meeting")?;
    let other = db.create_note_named("Other note", "Meeting")?;
    let t = Transcript {
        language: "en".into(),
        duration: 1.,
        words: vec![Word {
            start: 0.,
            end: 1.,
            text: "Audio".into(),
            join: false,
        }],
    };
    let clip = db.store(Path::new("one.wav"), &t, false, None)?;
    db.attach_transcript(clip.id, root.id)?;
    assert!(db.attach_transcript(clip.id, other.id).is_err());
    assert_eq!(db.sheet_text(root.id)?, "First note\n\nAudio");
    assert_eq!(db.sheet_text(other.id)?, "Other note");
    Ok(())
}

#[test]
fn sections_share_identity_and_export_in_order() -> Result<()> {
    let mut db = Library::open(Path::new(":memory:"))?;
    let root = db.create_note_named("First note", "My sheet")?;
    let t = Transcript {
        language: "en".into(),
        duration: 4.,
        words: vec![Word {
            start: 0.,
            end: 1.,
            text: "Second".into(),
            join: false,
        }],
    };
    let second = db.store(Path::new("two.wav"), &t, false, Some(root.id))?;
    assert_eq!(second.sheet, root.id);
    db.set_tags(root.id, "#exam")?;
    db.assign(second.id, 0, "Sara", false)?;
    db.rename(root.id, "Lecture")?;
    let entries = db.recent()?;
    assert!(
        entries
            .iter()
            .all(|e| e.title == "Lecture" && e.tags == ["exam"] && e.people == ["Sara"])
    );
    assert_eq!(db.sheet_text(root.id)?, "First note\n\nSecond");
    let md = db.sheet_markdown(root.id)?;
    assert!(md.find("First note").unwrap() < md.find("Second").unwrap());
    assert_eq!(md.matches("# Lecture").count(), 1);
    db.replace_transcript(&second, &t)?;
    assert!(
        db.archive_recording(second.id, Path::new("."), |_| panic!())
            .is_err()
    );
    assert_eq!(db.remove_section(&root)?, Some(second.id));
    let promoted = db.recent()?.pop().unwrap();
    assert_eq!(promoted.id, promoted.sheet);
    assert_eq!(promoted.title, "Lecture");
    assert_eq!(promoted.tags, ["exam"]);
    assert_eq!(promoted.people, ["Sara"]);
    Ok(())
}
impl Library {
    pub fn replace_transcript(&mut self, entry: &Entry, t: &Transcript) -> Result<Entry> {
        ensure!(!t.words.is_empty(), "No speech detected");
        let tx = self.0.transaction()?;
        ensure!(
            tx.execute(
                "UPDATE clips SET lang=?,duration=? WHERE id=? AND path=?",
                params![t.language, t.duration, entry.id, entry.path.to_str()]
            )? == 1,
            "Section unavailable"
        );
        let previous=tx.prepare("SELECT start,slot FROM words JOIN speaker_words USING(clip,n) WHERE clip=? ORDER BY n")?.query_map([entry.id],|r|Ok((r.get::<_,f32>(0)?,r.get::<_,i64>(1)?)))?.collect::<rusqlite::Result<Vec<_>>>()?;
        for table in ["words", "documents", "speaker_words"] {
            tx.execute(&format!("DELETE FROM {table} WHERE clip=?"), [entry.id])?;
        }
        let mut stmt = tx.prepare("INSERT INTO words VALUES(?,?,?,?,?,?)")?;
        // Keep verified people and voice profiles. Reassign each new word by
        // the preceding original timed word rather than generating new identities.
        let mut slots = tx.prepare("INSERT INTO speaker_words(clip,n,slot) VALUES(?,?,?)")?;
        for (i, w) in t.words.iter().enumerate() {
            stmt.execute(params![entry.id, i, w.start, w.end, w.text, w.join])?;
            if !previous.is_empty() {
                let j = previous
                    .partition_point(|(start, _)| *start <= w.start)
                    .saturating_sub(1);
                slots.execute(params![entry.id, i, previous[j].1])?;
            }
        }
        drop(slots);
        drop(stmt);
        tx.commit()?;
        let mut changed = entry.clone();
        changed.duration = t.duration;
        changed.language = t.language.clone();
        Ok(changed)
    }
    pub fn delete_sheet(&mut self, id: i64) -> Result<()> {
        let tx = self.0.transaction()?;
        ensure!(
            !tx.query_row(
                "SELECT EXISTS(SELECT 1 FROM capture_jobs WHERE sheet=?)",
                [id],
                |r| r.get::<_, bool>(0)
            )?,
            "Recover pending recordings first"
        );
        tx.execute(
            "DELETE FROM clips WHERE id IN (SELECT part FROM sections WHERE sheet=?)",
            [id],
        )?;
        ensure!(
            tx.execute(
                "DELETE FROM clips WHERE id=? AND id NOT IN(SELECT part FROM sections)",
                [id]
            )? == 1,
            "Unknown sheet"
        );
        tx.commit()?;
        Ok(())
    }
    pub fn remove_section(&mut self, e: &Entry) -> Result<Option<i64>> {
        let tx = self.0.transaction()?;
        let mut next = Some(e.sheet);
        if e.sheet == e.id {
            next = tx.query_row(
                "SELECT min(part) FROM sections WHERE sheet=?",
                [e.sheet],
                |r| r.get(0),
            )?;
            if let Some(promoted) = next {
                tx.execute(
                    "UPDATE capture_jobs SET sheet=? WHERE sheet=?",
                    params![promoted, e.sheet],
                )?;
                tx.execute("DELETE FROM sections WHERE part=?", [promoted])?;
                tx.execute(
                    "UPDATE sections SET sheet=? WHERE sheet=?",
                    params![promoted, e.sheet],
                )?;
                tx.execute(
                    "UPDATE clips SET title=(SELECT title FROM clips WHERE id=?) WHERE id=?",
                    params![e.id, promoted],
                )?;
                tx.execute("DELETE FROM automatic_titles WHERE clip=?", [promoted])?;
                tx.execute("UPDATE OR IGNORE declined_tags SET sheet=? WHERE sheet=?", params![promoted, e.sheet])?;
                tx.execute(
                    "UPDATE labels SET clip=? WHERE clip=?",
                    params![promoted, e.sheet],
                )?;
            }
        }
        ensure!(
            tx.execute("DELETE FROM clips WHERE id=?", [e.id])? == 1,
            "Section unavailable"
        );
        tx.commit()?;
        Ok(next)
    }
    pub fn archive_recording(
        &self,
        id: i64,
        dir: &Path,
        trash: impl FnOnce(&Path) -> Result<()>,
    ) -> Result<()> {
        let (path,bytes):(String,u64)=self.0.query_row("SELECT path,bytes FROM recordings JOIN clips c ON c.id=clip WHERE clip=? AND archived=0 AND NOT EXISTS(SELECT 1 FROM clips x WHERE x.path=c.path AND x.id<>c.id)",[id],|r|Ok((r.get(0)?,r.get(1)?)))?;
        let path = Path::new(&path);
        let meta = path.symlink_metadata()?;
        ensure!(
            meta.is_file()
                && meta.len() == bytes
                && path.parent() == Some(dir.canonicalize()?.as_path())
                && path.extension().is_some_and(|v| v == "wav")
                && path
                    .file_stem()
                    .and_then(|v| v.to_str())
                    .and_then(|v| v.strip_prefix("Recording-"))
                    .is_some_and(|v| v.parse::<u128>().is_ok()),
            "Invalid recording"
        );
        trash(path)?;
        self.0
            .execute("UPDATE recordings SET archived=1 WHERE clip=?", [id])?;
        Ok(())
    }
}

fn fold(value: &str) -> String {
    value
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .replace('ي', "ی")
        .replace('ك', "ک")
        .replace('‌', " ")
        .to_lowercase()
}
#[test]
fn idle_analysis_preserves_user_choices_and_skips_silent_sections() -> Result<()> {
    let mut db = Library::open(Path::new(":memory:"))?;
    let path = Path::new("source.wav");
    let mut t = Transcript {
        language: "en".into(),
        duration: 1.,
        words: vec![Word {start: 0., end: 1., text: "Audio".into(), join: false}],
    };
    let root = db.store_deferred(path, &t, false, None, &[])?;
    let part = db.store_deferred(path, &t, false, Some(root.id), &[])?;
    assert_eq!(db.pending_audio_titles()?, [root.id]);
    db.rename(root.id, "Manual")?;
    assert!(!db.finish_audio_title(root.id, Some("Late"))?);
    assert!(db.recent()?.iter().all(|e| e.title == "Manual"));
    let other = db.store_deferred(path, &t, false, None, &[])?;
    assert!(db.finish_audio_title(other.id, Some("Automatic"))?);
    assert!(!db.finish_audio_title(other.id, Some("Repeated"))?);
    assert!(db.pending_audio_titles()?.is_empty());

    let detection = |slot| crate::people::Detection {
        turns: vec![(slot,0.,1.)], ..Default::default()
    };
    assert!(db.missing_speakers()?.contains(&part.id));
    db.save_missing_detection(part.id, Path::new("another.wav"), detection(2))?;
    assert!(db.word_slots(part.id)?.is_empty());
    db.save_missing_detection(part.id, path, detection(3))?;
    db.save_missing_detection(part.id, path, detection(4))?;
    assert_eq!(db.word_slots(part.id)?, [3]);
    assert!(!db.missing_speakers()?.contains(&part.id));

    t.words.clear();
    assert!(db.store_deferred(path, &t, false, None, &[]).is_err());
    let recording = Path::new(env!("CARGO_MANIFEST_DIR")).join("Cargo.toml");
    db.register_capture(&recording, Some(root.id), "")?;
    let silent = db.store_deferred(&recording, &t, true, Some(root.id), &[])?;
    assert_eq!(silent.sheet, root.id);
    assert!(db.load(&silent)?.words.is_empty());
    assert!(!db.missing_speakers()?.contains(&silent.id));
    db.register_capture(&recording, None, "")?;
    let draft = db.store_deferred(&recording, &t, true, None, &[])?;
    assert!(db.recent()?.iter().any(|entry| entry.id == draft.id));
    db.attach_transcript(draft.id, root.id)?;
    assert!(db.recoveries()?.is_empty());
    Ok(())
}

#[test]
fn suggestions_use_edited_sections_and_leave_metadata_alone() -> Result<()> {
    let path = std::env::temp_dir().join(format!(
        "bobnevis-suggestions-{}-{}.sqlite",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)?
            .as_nanos()
    ));
    let mut db = Library::open(&path)?;
    let root = db.create_note_named("Hello", "My chosen date")?;
    db.set_tags(root.id, "#class/math")?;
    db.create_note("Unrelated lecture")?;
    let t = Transcript {
        language: "en".into(),
        duration: 1.,
        words: vec![Word {
            start: 0.,
            end: 1.,
            text: "Original topic".into(),
            join: false,
        }],
    };
    let child = db.store(Path::new("source.wav"), &t, false, Some(root.id))?;
    let mut doc = db.document(child.id, &t)?;
    doc.replace("Quantum physics".into());
    db.write_document(child.id, &doc)?;
    let suggestion = Library::sheet_suggestions(&path, root.id)?;
    assert_eq!(suggestion.title.as_deref(), Some("Quantum physics"));
    assert!(!suggestion.tags.is_empty());
    let tag = &suggestion.tags[0];
    db.decline_tag(root.id, tag)?;
    assert!(!Library::sheet_suggestions(&path, root.id)?.tags.contains(tag));
    for entry in db.recent()?.iter().filter(|e| e.sheet == root.id) {
        assert_eq!(entry.title, "My chosen date");
        assert_eq!(entry.tags, ["class/math"]);
    }
    assert_eq!(db.sheet_text(root.id)?, "Hello\n\nQuantum physics");
    drop(db);
    std::fs::remove_file(path)?;
    Ok(())
}

#[test]
fn search_uses_edited_body_and_links_to_child() -> Result<()> {
    let path = std::env::temp_dir().join(format!(
        "bobnevis-search-{}-{}.sqlite",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)?
            .as_nanos()
    ));
    let mut db = Library::open(&path)?;
    let root = db.create_note_named("First paragraph", "Lecture")?;
    let t = Transcript {
        language: "fa".into(),
        duration: 1.,
        words: vec![Word {
            start: 0.,
            end: 1.,
            text: "کلاس".into(),
            join: false,
        }],
    };
    let child = db.store(Path::new("source.wav"), &t, false, Some(root.id))?;
    assert_eq!(Library::search(&path, "كلاس")?[&root.id].0, child.id);
    db.write_document(
        child.id,
        &Document {
            body: "Study Biology".into(),
            spans: vec![],
        },
    )?;
    assert!(Library::search(&path, "کلاس")?.is_empty());
    assert_eq!(Library::search(&path, "BIOLOGY")?[&root.id].0, child.id);
    assert_eq!(Library::search(&path, "lecture")?[&root.id].0, root.id);
    drop(db);
    std::fs::remove_file(path)?;
    Ok(())
}

#[test]
fn recovery_excludes_inflight_and_deleted_sections() -> Result<()> {
    let mut db = Library::open(Path::new(":memory:"))?;
    let path = Path::new("../Packages/BobnevisKit/Tests/BobnevisKitTests/Fixtures/hello.wav");
    let other = Path::new("Recording-1798521649053.wav");
    let first = db.create_note_named("First", "Class")?;
    let t = Transcript {
        language: "en".into(),
        duration: 1.,
        words: vec![Word {
            start: 0.,
            end: 1.,
            text: "Hello".into(),
            join: false,
        }],
    };
    db.register_capture(path, Some(first.id), "")?;
    assert!(db.recoveries()?.is_empty());
    assert!(db.edit_recovery(path, None, "Busy").is_err());
    let saved = db.store(path, &t, true, Some(first.id))?;
    assert!(db.recoveries()?.is_empty());
    db.register_capture(other, Some(first.id), "")?;
    db.failed_capture(other)?;
    let list = db.recoveries()?;
    assert_eq!(list.len(), 1);
    assert!(list[0].created.starts_with("2026/12/"));
    assert_eq!(db.remove_section(&saved)?, Some(first.id));
    assert_eq!(db.recoveries()?.len(), 1);
    assert_eq!(db.recoveries()?[0].path, other);
    db.edit_recovery(other, None, "New")?;
    db.delete_sheet(first.id)?;
    assert_eq!(db.recoveries()?.len(), 1);
    assert_eq!(db.recoveries()?[0].sheet, None);
    Ok(())
}

#[test]
fn legacy_recovery_edits_and_retry_keep_the_chosen_target() -> Result<()> {
    let mut db = Library::open(Path::new(":memory:"))?;
    let path = Path::new("../Packages/BobnevisKit/Tests/BobnevisKitTests/Fixtures/hello.wav");
    db.begin_capture(path)?;
    assert!(db.recoveries()?[0].duration.is_some_and(|s| s > 0.));
    let dest = db.create_note_named("Class notes", "Class")?;
    db.edit_recovery(path, Some(dest.id), " Part one ")?;
    assert!(db.has_capture_for(dest.id)?);
    let row = db.recoveries()?.remove(0);
    assert_eq!(row.title, "Part one");
    assert_eq!(row.sheet, Some(dest.id));
    assert!(db.claim_capture(path, std::process::id())?);
    assert!(db.recoveries()?.is_empty());
    db.failed_capture(path)?;
    assert_eq!(db.recoveries()?.len(), 1);
    assert!(db.claim_capture(path, std::process::id())?);
    let t = Transcript {
        language: "en".into(),
        duration: 1.,
        words: vec![Word {
            start: 0.,
            end: 1.,
            text: "Example".into(),
            join: false,
        }],
    };
    let saved = db.store(path, &t, true, row.sheet)?;
    assert_eq!(saved.source(), "Part one");
    assert_eq!(saved.title, "Class");
    assert!(db.recoveries()?.is_empty());
    assert!(db.edit_recovery(path, None, "Gone").is_err());
    db.remove_section(&saved)?;
    assert!(db.pending()?.is_empty());
    assert!(db.recoveries()?.is_empty());
    Ok(())
}
