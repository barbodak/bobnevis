use super::{Desktop, Pane, PathBuf, Result};

// An uncommitted sheet has no library ID. Keep its identity separate from
// the title (several drafts can have the same default date).
#[derive(Clone, Debug)]
pub(super) struct Target {
    pub sheet: Option<i64>,
    pub generation: i64,
    pub title: String,
    pub tags: Vec<String>,
}
impl Target {
    pub fn owns(&self, sheet: Option<i64>, generation: i64) -> bool {
        self.sheet == sheet && (sheet.is_some() || self.generation == generation)
    }
    fn bind(&mut self, generation: i64, sheet: i64) {
        if self.owns(None, generation) {
            self.sheet = Some(sheet);
            self.tags.clear();
        }
    }
}

#[derive(Clone)]
pub(super) struct FileJob {
    pub path: PathBuf,
    pub target: Target,
    pub language: String,
    pub replacing: bool,
}

impl Desktop {
    pub fn target(&self) -> Target {
        Target {
            sheet: self.current.as_ref().map(|e| e.sheet),
            generation: self.generation,
            title: self.draft_title.clone(),
            tags: self.tools.draft_tags.clone(),
        }
    }
    pub fn on_target(&self, target: &Target) -> bool {
        target.owns(self.current.as_ref().map(|e| e.sheet), self.generation)
    }
    pub fn active_target(&self) -> Option<&Target> {
        self.capture
            .as_ref()
            .map(|c| &c.target)
            .or_else(|| self.file.as_ref().map(|j| &j.target))
    }
    pub fn viewing_work(&self) -> bool {
        self.org.pane == Pane::Project && self.active_target().is_some_and(|t| self.on_target(t))
    }
    fn targets_mut(&mut self) -> impl Iterator<Item = &mut Target> {
        self.capture.iter_mut().map(|c| &mut c.target).chain(
            self.file
                .iter_mut()
                .chain(&mut self.queue)
                .chain(&mut self.failed)
                .map(|j| &mut j.target),
        )
    }
    pub fn bind_draft(&mut self, generation: i64, sheet: i64) {
        for target in self.targets_mut() {
            target.bind(generation, sheet)
        }
    }
    pub fn sync_draft(&mut self) -> Result<()> {
        if self.current.is_some() {
            return Ok(());
        }
        let draft = self.target();
        for t in self
            .targets_mut()
            .filter(|t| t.owns(None, draft.generation))
        {
            t.clone_from(&draft);
        }
        if self.viewing_capture() {
            self.save_capture_target()?
        }
        Ok(())
    }
    pub fn go_to_work(&mut self) {
        if self.viewing_work() {
            return;
        }
        let Some(target) = self.active_target().cloned() else {
            return;
        };
        if let Some(id) = target.sheet {
            if let Some(e) = self.history.iter().find(|e| e.id == id).cloned() {
                self.org.group = None;
                self.select(e);
            }
        } else {
            self.open_draft(target.generation)
        }
    }
    pub fn open_draft(&mut self, id: i64) {
        if self.org.pane == Pane::Project && self.current.is_none() && self.generation == id {
            return;
        }
        let Some(target) = self.targets_mut().find(|t| t.owns(None, id)).cloned() else {
            return;
        };
        self.new_sheet();
        let generation = self.generation;
        for t in self.targets_mut().filter(|t| t.owns(None, id)) {
            t.generation = generation;
        }
        self.draft_title = target.title;
        self.tools.draft_tags = target.tags;
        self.focus_title = false;
    }
    pub fn enqueue(&mut self, paths: &[PathBuf]) {
        if self.org.pane != Pane::Project {
            self.new_sheet()
        }
        let target = self.target();
        let language = self.language.clone();
        self.queue.extend(paths.iter().map(|path| FileJob {
            path: path.clone(),
            target: target.clone(),
            language: language.clone(),
            replacing: false,
        }));
        self.next_file();
    }
}

#[test]
fn same_title_drafts_bind_only_their_own_files() {
    let mut first = Target {
        sheet: None,
        generation: 1,
        title: "Today".into(),
        tags: vec!["alpha".into()],
    };
    let mut second = Target {
        generation: 2,
        tags: vec!["beta".into()],
        ..first.clone()
    };
    first.bind(1, 21);
    second.bind(1, 21);
    assert!(first.owns(Some(21), 3));
    assert!(second.owns(None, 2));
    assert_eq!(second.tags, ["beta"]);
    assert!(!first.owns(None, 1));
    first.bind(1, 22);
    assert_eq!(first.sheet, Some(21));
}
