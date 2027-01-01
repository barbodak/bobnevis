use crate::library::Library;
use anyhow::{Result, ensure};
use rusqlite::{Connection, params};
use std::collections::{BTreeMap, HashSet};

#[derive(Clone, Debug)]
pub struct Contact {
    pub id: i64,
    pub name: String,
    pub tag: String,
    pub learned: usize,
    vector: Vec<f32>,
}
#[derive(Clone, Debug)]
pub struct Speaker {
    pub slot: i64,
    pub person: Option<i64>,
    pub name: String,
    pub suggestion: Option<i64>,
}
#[derive(Default, Debug)]
pub struct Detection {
    pub turns: Vec<(i64, f32, f32)>,
    pub voices: BTreeMap<i64, Vec<f32>>,
}
#[derive(Default, Debug)]
pub struct Stats {
    pub talks: Vec<i64>,
    pub total: f64,
    pub last: String,
    pub words: usize,
    pub seconds: f64,
    pub frequent: Vec<(String, usize)>,
    pub together: Vec<(String, usize)>,
}
pub fn tags(text: &str) -> Result<Vec<String>> {
    let mut result = Vec::new();
    for tag in text.split(|c: char| c.is_whitespace() || [',', '،'].contains(&c)) {
        let name = tag.trim_start_matches('#').to_lowercase();
        if name.is_empty() {
            continue;
        }
        ensure!(
            name.split('/').all(|part| !part.is_empty()
                && part
                    .chars()
                    .all(|c| c.is_alphanumeric() || ['-', '_', '‌'].contains(&c))),
            "نمونهٔ برچسب: #درس/هفته-اول"
        );
        if !result.contains(&name) {
            result.push(name)
        }
    }
    Ok(result)
}
fn validate(name: &str) -> Result<()> {
    ensure!(
        !name.trim().is_empty()
            && !name.contains(['[', ']', '\n', '\r', '|'])
            && name.chars().count() <= 96,
        "یک نام معتبر وارد کنید."
    );
    Ok(())
}
fn ensure_contact(db: &Connection, name: &str) -> Result<i64> {
    let name = name.trim();
    validate(name)?;
    db.execute("INSERT INTO contacts(name,tag) VALUES(?, '#' || upper(hex(randomblob(3)))) ON CONFLICT(name) DO NOTHING",[name])?;
    Ok(db.query_row("SELECT id FROM contacts WHERE name=?", [name], |r| r.get(0))?)
}
fn decode(data: Vec<u8>) -> Vec<f32> {
    data.chunks_exact(4)
        .map(|v| f32::from_le_bytes(v.try_into().unwrap()))
        .collect()
}
fn distance(a: &[f32], b: &[f32]) -> Option<f32> {
    if a.len() != b.len() {
        return None;
    }
    let mut aa = 0.;
    let mut bb = 0.;
    let mut ab = 0.;
    for (&x, &y) in a.iter().zip(b) {
        aa += x * x;
        bb += y * y;
        ab += x * y;
    }
    (aa > 0. && bb > 0.).then(|| 1. - ab / (aa * bb).sqrt())
}
impl Library {
    pub(crate) fn prepare_people(db: &Connection) -> Result<()> {
        db.execute_batch("CREATE TABLE IF NOT EXISTS contacts(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT UNIQUE COLLATE NOCASE NOT NULL,tag TEXT NOT NULL UNIQUE);
            CREATE TABLE IF NOT EXISTS speakers(clip INTEGER REFERENCES clips ON DELETE CASCADE, slot INTEGER NOT NULL, person INTEGER REFERENCES contacts ON DELETE SET NULL, alias TEXT, voice BLOB,PRIMARY KEY(clip,slot), UNIQUE(clip,person));
            CREATE TABLE IF NOT EXISTS speaker_words(clip INTEGER, n INTEGER,slot INTEGER,PRIMARY KEY(clip,n),FOREIGN KEY(clip,slot) REFERENCES speakers ON DELETE CASCADE);
            CREATE TABLE IF NOT EXISTS declined(clip INTEGER,slot INTEGER,person INTEGER REFERENCES contacts ON DELETE CASCADE,PRIMARY KEY(clip,slot,person), FOREIGN KEY(clip,slot) REFERENCES speakers ON DELETE CASCADE);")?;
        if db.query_row(
            "SELECT EXISTS(SELECT 1 FROM labels WHERE kind='person')",
            [],
            |r| r.get::<_, bool>(0),
        )? {
            let tx = db.unchecked_transaction()?;
            let legacy = tx
                .prepare("SELECT clip,value FROM labels WHERE kind='person'")?
                .query_map([], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?)))?
                .collect::<rusqlite::Result<Vec<_>>>()?;
            for (id, name) in legacy {
                let contact = ensure_contact(&tx, &name)?;
                tx.execute("INSERT OR IGNORE INTO speakers(clip,slot,person) SELECT ?1,min(0,coalesce(min(slot),0))-1,?2 FROM speakers WHERE clip=?1",params![id,contact])?;
            }
            tx.execute("DELETE FROM labels WHERE kind='person'", [])?;
            tx.commit()?;
        }
        Ok(())
    }
    pub fn set_tags(&mut self, clip: i64, raw: &str) -> Result<()> {
        let tx = self.0.transaction()?;
        tx.execute("DELETE FROM labels WHERE clip=? AND kind='tag'", [clip])?;
        for t in tags(raw)? {
            tx.execute("INSERT INTO labels VALUES(?,'tag',?)", params![clip, t])?;
        }
        tx.commit()?;
        Ok(())
    }
    pub fn contacts(&self) -> Result<Vec<Contact>> {
        let mut contacts = self
            .0
            .prepare("SELECT id,name,tag FROM contacts ORDER BY name")?
            .query_map([], |r| {
                Ok(Contact {
                    id: r.get(0)?,
                    name: r.get(1)?,
                    tag: r.get(2)?,
                    learned: 0,
                    vector: vec![],
                })
            })?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        let mut q = self
            .0
            .prepare("SELECT voice FROM speakers WHERE person=? AND voice IS NOT NULL")?;
        for contact in &mut contacts {
            for v in q.query_map([contact.id], |r| r.get::<_, Vec<u8>>(0))? {
                let v = decode(v?);
                if v.is_empty() {
                    continue;
                }
                if contact.vector.is_empty() {
                    contact.vector = vec![0.; v.len()];
                }
                if contact.vector.len() != v.len() {
                    continue;
                }
                for (a, b) in contact.vector.iter_mut().zip(v) {
                    *a += b;
                }
                contact.learned += 1;
            }
        }
        Ok(contacts)
    }
    pub fn rename_contact(&self, id: i64, name: &str) -> Result<()> {
        validate(name)?;
        self.0.execute(
            "UPDATE contacts SET name=? WHERE id=?",
            params![name.trim(), id],
        )?;
        Ok(())
    }
    pub fn delete_contact(&self, id: i64) -> Result<()> {
        self.0.execute("DELETE FROM contacts WHERE id=?", [id])?;
        Ok(())
    }
    pub fn assign(&mut self, clip: i64, slot: i64, name: &str, local: bool) -> Result<()> {
        let tx = self.0.transaction()?;
        let name = name.trim();
        if !name.is_empty() {
            validate(name)?
        }
        let person = if local || name.is_empty() {
            None
        } else {
            Some(ensure_contact(&tx, name)?)
        };
        tx.execute(
            "UPDATE speakers SET person=NULL WHERE clip=? AND person=?",
            params![clip, person],
        )?;
        tx.execute("INSERT INTO speakers(clip,slot,person,alias) VALUES(?,?,?,?) ON CONFLICT(clip,slot) DO UPDATE SET person=excluded.person,alias=excluded.alias",params![clip,slot,person,(local&&!name.is_empty()).then_some(name)])?;
        tx.execute(
            "DELETE FROM speakers WHERE clip=? AND slot<0 AND person IS NULL AND alias IS NULL",
            [clip],
        )?;
        tx.commit()?;
        Ok(())
    }
    pub fn reject(&self, clip: i64, slot: i64, id: i64) -> Result<()> {
        self.0.execute(
            "INSERT OR IGNORE INTO declined VALUES(?,?,?)",
            [clip, slot, id],
        )?;
        Ok(())
    }
    pub fn speakers(&self, clip: i64, contacts: &[Contact]) -> Result<Vec<Speaker>> {
        let rows=self.0.prepare("SELECT slot,person,coalesce(name,alias,''),coalesce(voice,x'') FROM speakers LEFT JOIN contacts ON contacts.id=person WHERE clip=? AND (slot>=0 OR person IS NOT NULL OR alias IS NOT NULL) ORDER BY slot>=0 DESC,slot")?.query_map([clip],|r|Ok((Speaker{slot:r.get(0)?,person:r.get(1)?,name:r.get(2)?,suggestion:None},decode(r.get(3)?))))?.collect::<rusqlite::Result<Vec<_>>>()?;
        let mut taken = rows
            .iter()
            .filter_map(|(s, _)| s.person)
            .collect::<HashSet<_>>();
        let declined = self
            .0
            .prepare("SELECT slot,person FROM declined WHERE clip=?")?
            .query_map([clip], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, i64>(1)?)))?
            .collect::<rusqlite::Result<HashSet<_>>>()?;
        let mut result = vec![];
        let mut matches = vec![];
        for (s, v) in rows {
            if s.name.is_empty() && !v.is_empty() {
                let mut ranked = contacts
                    .iter()
                    .filter(|p| !taken.contains(&p.id) && !declined.contains(&(s.slot, p.id)))
                    .filter_map(|p| Some((distance(&v, &p.vector)?, p.id)))
                    .collect::<Vec<_>>();
                ranked.sort_by(|a, b| a.0.total_cmp(&b.0));
                if let Some(&(d, id)) = ranked.first()
                    && d < 0.4
                    && ranked.get(1).is_none_or(|next| next.0 - d >= 0.08)
                {
                    matches.push((d, id, result.len()))
                }
            }
            result.push(s);
        }
        matches.sort_by(|a, b| a.0.total_cmp(&b.0));
        for (_, id, index) in matches {
            if taken.insert(id) {
                result[index].suggestion = Some(id)
            }
        }
        Ok(result)
    }
    pub fn missing_speakers(&self) -> Result<Vec<i64>> {
        Ok(self.0.prepare(
            "SELECT id FROM clips LEFT JOIN recordings r ON r.clip=id
             WHERE path<>'' AND coalesce(r.archived,0)=0
             AND EXISTS (SELECT 1 FROM words WHERE clip=id)
             AND NOT EXISTS (SELECT 1 FROM speaker_words WHERE clip=id)
             ORDER BY id DESC"
        )?.query_map([], |r| r.get(0))?.collect::<rusqlite::Result<_>>()?)
    }

    /// The clip may have been removed or replaced while SpeakerKit was running.
    pub fn save_missing_detection(&mut self, clip: i64, path: &std::path::Path, d: Detection) -> Result<()> {
        let tx = self.0.transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
        if tx.query_row(
            "SELECT EXISTS(SELECT 1 FROM clips LEFT JOIN recordings r ON r.clip=id
             WHERE id=?1 AND path=?2 AND coalesce(r.archived,0)=0
             AND NOT EXISTS (SELECT 1 FROM speaker_words WHERE clip=?1))",
            params![clip,path.to_str()], |row| row.get::<_,bool>(0))? {
            Self::write_detection(&tx, clip, d)?;
        }
        tx.commit()?;
        Ok(())
    }
    pub fn save_detection(&mut self, clip: i64, d: Detection) -> Result<()> {
        let tx = self.0.transaction()?;
        Self::write_detection(&tx, clip, d)?;
        tx.commit()?;
        Ok(())
    }

    fn write_detection(tx: &rusqlite::Transaction<'_>, clip: i64, d: Detection) -> Result<()> {
        ensure!(!d.turns.is_empty(), "گوینده‌ای پیدا نشد.");
        for &(slot, _, _) in &d.turns {
            let voice = d
                .voices
                .get(&slot)
                .map(|v| v.iter().flat_map(|x| x.to_le_bytes()).collect::<Vec<_>>());
            tx.execute(
                "INSERT OR IGNORE INTO speakers(clip,slot,voice) VALUES(?,?,?)",
                params![clip, slot, voice],
            )?;
        }
        let mut words = tx.prepare("SELECT n,start,stop FROM words WHERE clip=? ORDER BY n")?;
        let mut i = 0;
        for row in words.query_map([clip], |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, f32>(1)?,
                r.get::<_, f32>(2)?,
            ))
        })? {
            let (n, start, stop) = row?;
            while i + 1 < d.turns.len() && d.turns[i].2 < start {
                i += 1;
            }
            let mut slot = d.turns[i].0;
            let mut score = f32::NEG_INFINITY;
            for &(speaker, a, b) in &d.turns[i.saturating_sub(1)..] {
                let overlap = b.min(stop) - a.max(start);
                if overlap > score {
                    slot = speaker;
                    score = overlap
                }
                if a > stop {
                    break;
                }
            }
            tx.execute(
                "INSERT OR REPLACE INTO speaker_words VALUES(?,?,?)",
                params![clip, n, slot],
            )?;
        }
        drop(words);
        Ok(())
    }
    /// Label updates should not load voice embeddings or rerun contact matching.
    pub fn speaker_names(&self, clip: i64) -> Result<Vec<(i64, String)>> {
        Ok(self.0.prepare("SELECT slot,coalesce(name,alias,'') FROM speakers LEFT JOIN contacts ON contacts.id=person WHERE clip=? AND slot>=0")?
            .query_map([clip],|row|Ok((row.get(0)?,row.get(1)?)))?.collect::<rusqlite::Result<_>>()?)
    }
    pub fn word_slots(&self, clip: i64) -> Result<Vec<i64>> {
        Ok(self
            .0
            .prepare("SELECT slot FROM speaker_words WHERE clip=? ORDER BY n")?
            .query_map([clip], |r| r.get(0))?
            .collect::<rusqlite::Result<Vec<_>>>()?)
    }
    pub fn speaker_count(&self, sheet: i64) -> Result<usize> {
        Ok(self.0.query_row("SELECT COUNT(DISTINCT CASE WHEN person IS NOT NULL THEN 'p'||person WHEN alias IS NOT NULL THEN 'a'||replace(alias,' · هم‌زمان','') ELSE clip||':'||slot END) FROM speakers WHERE clip=?1 OR clip IN(SELECT part FROM sections WHERE sheet=?1)",[sheet],|r|r.get(0))?)
    }
    pub fn stats(&self, id: i64) -> Result<Stats> {
        let mut stats = Stats::default();
        let mut clips=self.0.prepare("SELECT DISTINCT clip,strftime('%Y/%m/%d',created,'unixepoch','localtime') FROM speakers JOIN clips ON id=clip WHERE person=? ORDER BY created DESC")?;
        for pair in clips.query_map([id], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?)))? {
            let (clip, date) = pair?;
            if stats.talks.is_empty() {
                stats.last = date
            }
            stats.talks.push(clip);
        }
        stats.total=self.0.query_row("SELECT COALESCE(sum(stop-start),0.0) FROM words WHERE clip IN(SELECT clip FROM speakers WHERE person=?)",[id],|r|r.get(0))?;
        let mut counts = BTreeMap::<String, usize>::new();
        let mut q=self.0.prepare("SELECT token,stop-start,joined FROM words JOIN speaker_words USING(clip,n) JOIN speakers USING(clip,slot) WHERE person=?")?;
        for row in q.query_map([id], |r| {
            Ok((
                r.get::<_, String>(0)?,
                r.get::<_, f64>(1)?,
                r.get::<_, bool>(2)?,
            ))
        })? {
            let (word, seconds, join) = row?;
            stats.seconds += seconds;
            if !join {
                stats.words += 1;
            }
            let word = word
                .trim_matches(|c: char| !c.is_alphanumeric())
                .to_lowercase()
                .replace('ي', "ی")
                .replace('ك', "ک");
            if word.chars().count() > 2
                && !crate::title::filler(&word)
                && !matches!(
                    word.as_str(),
                    "but"
                        | "for"
                        | "with"
                        | "they"
                        | "your"
                        | "have"
                        | "from"
                        | "just"
                        | "there"
                        | "what"
                        | "اینا"
                        | "هست"
                        | "های"
                        | "اینکه"
                        | "باید"
                        | "بود"
                        | "میشه"
                        | "می‌شه"
                        | "برای"
                        | "نیست"
                        | "کرد"
                        | "می‌کنم"
                        | "داریم"
                )
            {
                *counts.entry(word).or_default() += 1;
            }
        }
        stats.frequent = counts.into_iter().collect();
        stats.frequent.sort_by_key(|t| std::cmp::Reverse(t.1));
        stats.frequent.truncate(8);
        stats.together=self.0.prepare("SELECT name,count(*) FROM speakers a JOIN speakers b USING(clip) JOIN contacts ON b.person=contacts.id WHERE a.person=?1 AND b.person<>?1 GROUP BY b.person ORDER BY count(*) DESC LIMIT 5")?.query_map([id],|r|Ok((r.get(0)?,r.get(1)?)))?.collect::<rusqlite::Result<_>>()?;
        Ok(stats)
    }
}
#[test]
fn speakers_profiles_and_aliases() -> Result<()> {
    use crate::{Transcript, Word};
    let mut db = Library::open(std::path::Path::new(":memory:"))?;
    let t = Transcript {
        language: "en".into(),
        duration: 4.,
        words: vec![
            Word {
                start: 0.,
                end: 1.,
                text: "First".into(),
                join: false,
            },
            Word {
                start: 2.,
                end: 3.,
                text: "Next".into(),
                join: false,
            },
        ],
    };
    let detect = || Detection {
        turns: vec![(0, 0., 1.7), (1, 1.7, 4.)],
        voices: BTreeMap::from([(0, vec![1., 0.]), (1, vec![0., 1.])]),
    };
    let a = db.save(std::path::Path::new("one.wav"), &t)?.id;
    let b = db.save(std::path::Path::new("two.wav"), &t)?.id;
    db.save_detection(a, detect())?;
    db.save_detection(b, detect())?;
    db.assign(a, 0, "Sam", false)?;
    db.assign(a, 1, "Only here", true)?;
    db.set_tags(a, "#course/one #course/one")?;
    assert!(db.set_tags(a, "#bad//path").is_err());
    let c = db.contacts()?;
    assert_eq!(c.len(), 1);
    let id = c[0].id;
    assert_eq!(db.stats(id)?.words, 1);
    assert_eq!(db.word_slots(a)?, [0, 1]);
    assert_eq!(db.speakers(b, &c)?[0].suggestion, Some(id));
    db.reject(b, 0, id)?;
    assert_eq!(db.speakers(b, &c)?[0].suggestion, None);
    db.rename_contact(id, "Sara")?;
    assert_eq!(db.contacts()?[0].tag, c[0].tag);
    let entry = db.recent()?.pop().unwrap();
    assert_eq!(entry.people, ["Sara"]);
    assert_eq!(entry.tags, ["course/one"]);
    db.assign(a, 1, "Sara", false)?;
    assert_eq!(db.speakers(a, &c)?[0].person, None);
    db.delete_contact(id)?;
    assert!(db.recent()?.iter().all(|e| e.people.is_empty()));
    assert_eq!(db.load(&entry)?.words, t.words);
    Ok(())
}
