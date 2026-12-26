use anyhow::{Result, ensure};
use bobnevis_core::{Engine, library::Library, models_dir};
use std::{env, path::PathBuf, time::Instant};
fn main() -> Result<()> {
    let mut args = env::args_os().skip(1).peekable();
    ensure!(args.peek().is_some(), "Pass one or more local audio files");
    let mut engine = Engine::load(models_dir())?;
    let mut db = env::var_os("BOBNEVIS_HISTORY")
        .map(|p| Library::open(&PathBuf::from(p)))
        .transpose()?;
    for file in args {
        let path = PathBuf::from(file).canonicalize()?;
        let start = Instant::now();
        let t = engine.file(&path)?;
        if let Some(db) = db.as_mut() {
            let e = db.save(&path, &t)?;
            ensure!(db.load(&e)?.words == t.words, "Stored word times differ");
        }
        eprintln!(
            "{} · {:.1}s · {} words · {:.3}s elapsed",
            t.language,
            t.duration,
            t.words.len(),
            start.elapsed().as_secs_f64()
        );
        if env::var_os("BOBNEVIS_TIMES").is_some() {
            for w in t.words {
                println!("{:.3}\t{:.3}\t{}", w.start, w.end, w.text)
            }
        } else {
            println!("{}", t.text())
        }
    }
    Ok(())
}
