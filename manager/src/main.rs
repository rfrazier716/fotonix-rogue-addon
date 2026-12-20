//! Fotonix Manager: a tiny egui app for installing/uninstalling rfrazier716's
//! WoW addon modules into a Steam Deck Proton prefix.
//!
//! Flow: fetch manifest.json from the GitHub repo (raw), list modules,
//! Install downloads that module's files into <AddOns>/<ModuleId>/,
//! Uninstall deletes that folder. The AddOns path is auto-detected
//! (Steam compatdata, Lutris, Heroic, Bottles) and remembered.
//!
//! The repo slug is baked in as REPO below. FOTONIX_REPO=owner/repo
//! overrides it, e.g. to test a fork PR.

use eframe::egui;
use serde::Deserialize;
use std::fs;
use std::path::{Path, PathBuf};

/// Baked-in repo slug. The manager pulls manifest.json and module files
/// from here; branch selection happens at runtime.
const REPO: &str = "rfrazier716/fotonix-rogue-addon";

#[derive(Deserialize, Clone)]
struct Manifest {
    modules: Vec<Module>,
}

#[derive(Deserialize, Clone)]
struct Module {
    id: String,
    name: String,
    description: String,
    version: String,
    files: Vec<String>,
    /// Third-party addons this module needs (e.g. TrepDB spawn data).
    /// Surfaced in the UI with install instructions; never downloaded
    /// by the manager.
    #[serde(default)]
    dependencies: Vec<Dependency>,
}

#[derive(Deserialize, Clone)]
struct Dependency {
    name: String,
    /// Folder name to look for inside the AddOns directory.
    folder: String,
    url: String,
    note: String,
}

struct App {
    repo: String,
    branch: String,
    branches: Vec<String>,
    manifest: Option<Manifest>,
    addons_candidates: Vec<PathBuf>,
    selected: usize,
    status: String,
}

fn home() -> PathBuf {
    PathBuf::from(std::env::var("HOME").unwrap_or_default())
}

fn config_path() -> PathBuf {
    home().join(".config/fotonix-manager/config.toml")
}

fn saved_addons_path() -> Option<PathBuf> {
    let p = home().join(".config/fotonix-rogue/addons-path");
    let s = fs::read_to_string(p).ok()?;
    let path = PathBuf::from(s.trim());
    path.is_dir().then_some(path)
}

fn save_addons_path(path: &Path) {
    let dir = home().join(".config/fotonix-rogue");
    let _ = fs::create_dir_all(&dir);
    let _ = fs::write(dir.join("addons-path"), path.display().to_string());
}

fn load_repo() -> String {
    if let Ok(r) = std::env::var("FOTONIX_REPO") {
        return r;
    }
    if let Ok(text) = fs::read_to_string(config_path()) {
        for line in text.lines() {
            if let Some(rest) = line.trim().strip_prefix("repo") {
                if let Some(val) = rest.split('=').nth(1) {
                    return val.trim().trim_matches('"').to_string();
                }
            }
        }
    }
    REPO.to_string()
}

/// Walk a root a few levels deep looking for .../Interface/AddOns folders
/// under a World of Warcraft install.
fn scan(root: &Path, depth: usize, out: &mut Vec<PathBuf>) {
    if depth == 0 {
        return;
    }
    let Ok(entries) = fs::read_dir(root) else { return };
    for entry in entries.flatten() {
        let path = entry.path();
        if !path.is_dir() {
            continue;
        }
        let s = path.to_string_lossy();
        if s.contains("World of Warcraft") && s.ends_with("Interface/AddOns") {
            out.push(path.clone());
        }
        scan(&path, depth - 1, out);
    }
}

fn find_addons_candidates() -> Vec<PathBuf> {
    let mut out = Vec::new();
    if let Some(saved) = saved_addons_path() {
        out.push(saved);
    }
    let h = home();
    let roots = [
        h.join(".steam/steam/steamapps/compatdata"),
        h.join(".local/share/Steam/steamapps/compatdata"),
        h.join("Games"),
        h.join(".local/share/lutris"),
        h.join(".var/app/com.usebottles.bottles/data/bottles/bottles"),
    ];
    for root in &roots {
        if root.is_dir() {
            scan(root, 8, &mut out);
        }
    }
    out.sort();
    out.dedup();
    out
}

impl App {
    fn new() -> Self {
        let mut app = App {
            repo: load_repo(),
            branch: std::env::var("FOTONIX_BRANCH").unwrap_or_else(|_| "main".into()),
            branches: vec!["main".into()],
            manifest: None,
            addons_candidates: find_addons_candidates(),
            selected: 0,
            status: String::new(),
        };
        app.refresh_branches();
        app.refresh_manifest();
        app
    }

    fn raw_base(&self) -> String {
        format!(
            "https://raw.githubusercontent.com/{}/{}/",
            self.repo, self.branch
        )
    }

    /// Branch list from the GitHub API. PR branches in this repo show up
    /// here too, so selecting one installs that PR's addon code.
    /// (Fork PRs live in the fork; point FOTONIX_REPO at the fork for those.)
    fn refresh_branches(&mut self) {
        #[derive(Deserialize)]
        struct Branch {
            name: String,
        }
        let url = format!(
            "https://api.github.com/repos/{}/branches?per_page=100",
            self.repo
        );
        if let Ok(resp) = ureq::get(&url).set("User-Agent", "fotonix-manager").call() {
            if let Ok(text) = resp.into_string() {
                if let Ok(list) = serde_json::from_str::<Vec<Branch>>(&text) {
                    if !list.is_empty() {
                        self.branches = list.into_iter().map(|b| b.name).collect();
                        if !self.branches.contains(&self.branch) {
                            self.branch = self.branches[0].clone();
                        }
                    }
                }
            }
        }
    }

    fn refresh_manifest(&mut self) {
        let url = format!("{}manifest.json", self.raw_base());
        match ureq::get(&url).call() {
            Ok(resp) => match resp.into_string() {
                Ok(text) => match serde_json::from_str::<Manifest>(&text) {
                    Ok(m) => {
                        self.status = format!("Loaded {} module(s) from {}", m.modules.len(), self.repo);
                        self.manifest = Some(m);
                    }
                    Err(e) => self.status = format!("Manifest parse error: {e}"),
                },
                Err(e) => self.status = format!("Manifest read error: {e}"),
            },
            Err(e) => self.status = format!("Could not fetch {url}: {e}"),
        }
    }

    fn addons_dir(&self) -> Option<PathBuf> {
        self.addons_candidates.get(self.selected).cloned()
    }

    fn install(&mut self, module: &Module) {
        let Some(addons) = self.addons_dir() else {
            self.status = "No AddOns folder selected.".into();
            return;
        };
        let dest = addons.join(&module.id);
        if let Err(e) = fs::create_dir_all(&dest) {
            self.status = format!("Could not create {}: {e}", dest.display());
            return;
        }
        for file in &module.files {
            let url = format!("{}{}", self.raw_base(), file);
            let file_name = Path::new(file).file_name().unwrap_or_default();
            match ureq::get(&url).call() {
                Ok(resp) => {
                    let mut bytes = Vec::new();
                    use std::io::Read;
                    if resp.into_reader().read_to_end(&mut bytes).is_ok() {
                        if let Err(e) = fs::write(dest.join(file_name), bytes) {
                            self.status = format!("Write failed for {file}: {e}");
                            return;
                        }
                    }
                }
                Err(e) => {
                    self.status = format!("Download failed for {file}: {e}");
                    return;
                }
            }
        }
        let _ = fs::write(
            dest.join(".fotonix-branch"),
            format!("branch={}\nversion={}\n", self.branch, module.version),
        );
        save_addons_path(&addons);
        self.status = format!(
            "Installed {} {} from branch '{}' to {}. Restart WoW or relog, then enable it in the AddOns list.",
            module.name,
            module.version,
            self.branch,
            dest.display()
        );
    }

    fn uninstall(&mut self, module: &Module) {
        let Some(addons) = self.addons_dir() else { return };
        let dest = addons.join(&module.id);
        match fs::remove_dir_all(&dest) {
            Ok(()) => self.status = format!("Removed {}.", dest.display()),
            Err(e) => self.status = format!("Could not remove {}: {e}", dest.display()),
        }
    }
}

impl eframe::App for App {
    fn update(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        // Big text and buttons: usable with trackpad/controller in Gaming Mode.
        ctx.set_pixels_per_point(1.4);

        egui::CentralPanel::default().show(ctx, |ui| {
            ui.heading("Fotonix Manager");
            ui.label(format!("Repo: {}", self.repo));
            ui.separator();

            ui.horizontal(|ui| {
                ui.label("Branch (PR branches included):");
                let mut changed = false;
                egui::ComboBox::from_id_salt("branch")
                    .selected_text(self.branch.clone())
                    .show_ui(ui, |ui| {
                        for b in self.branches.clone() {
                            if ui
                                .selectable_value(&mut self.branch, b.clone(), &b)
                                .changed()
                            {
                                changed = true;
                            }
                        }
                    });
                if changed {
                    self.refresh_manifest();
                }
            });
            ui.label("WoW AddOns folder (in your Proton prefix):");
            if self.addons_candidates.is_empty() {
                ui.colored_label(
                    egui::Color32::RED,
                    "None found. Install WoW first, or set the path with install.sh.",
                );
            } else {
                let current = self
                    .addons_candidates
                    .get(self.selected)
                    .map(|p| p.display().to_string())
                    .unwrap_or_default();
                egui::ComboBox::from_id_salt("addons_path")
                    .selected_text(current)
                    .width(560.0)
                    .show_ui(ui, |ui| {
                        for (i, path) in self.addons_candidates.iter().enumerate() {
                            ui.selectable_value(&mut self.selected, i, path.display().to_string());
                        }
                    });
            }

            if ui.button("Refresh branches and modules").clicked() {
                self.addons_candidates = find_addons_candidates();
                self.refresh_branches();
                self.refresh_manifest();
            }
            ui.separator();

            let modules: Vec<Module> = self
                .manifest
                .as_ref()
                .map(|m| m.modules.clone())
                .unwrap_or_default();

            for module in &modules {
                ui.group(|ui| {
                    ui.horizontal(|ui| {
                        ui.strong(&module.name);
                        ui.label(format!("v{}", module.version));
                    });
                    ui.label(&module.description);
                    for dep in &module.dependencies {
                        let dep_installed = self
                            .addons_dir()
                            .map(|d| d.join(&dep.folder).is_dir())
                            .unwrap_or(false);
                        if dep_installed {
                            ui.colored_label(
                                egui::Color32::GREEN,
                                format!("Dependency {}: found in AddOns folder.", dep.name),
                            );
                        } else {
                            ui.colored_label(
                                egui::Color32::YELLOW,
                                format!(
                                    "Dependency {}: not found in AddOns folder.",
                                    dep.name
                                ),
                            );
                        }
                        ui.label(&dep.note);
                        ui.hyperlink_to(format!("Get {} (CurseForge)", dep.name), &dep.url);
                    }

                    let installed = self
                        .addons_dir()
                        .map(|d| d.join(&module.id).is_dir())
                        .unwrap_or(false);
                    ui.horizontal(|ui| {
                        let label = if installed { "Reinstall / Update" } else { "Install" };
                        if ui.button(label).clicked() {
                            self.install(module);
                        }
                        if installed && ui.button("Uninstall").clicked() {
                            self.uninstall(module);
                        }
                        if installed {
                            let marker = self
                                .addons_dir()
                                .and_then(|d| {
                                    fs::read_to_string(
                                        d.join(&module.id).join(".fotonix-branch"),
                                    )
                                    .ok()
                                })
                                .unwrap_or_default();
                            let branch = marker
                                .lines()
                                .find_map(|l| l.strip_prefix("branch="))
                                .unwrap_or("unknown");
                            ui.colored_label(
                                egui::Color32::GREEN,
                                format!("installed (branch: {branch})"),
                            );
                        }
                    });
                });
            }

            ui.separator();
            ui.label(&self.status);
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn repo_manifest_parses_with_both_addons() {
        let text = include_str!("../../manifest.json");
        let manifest: Manifest = serde_json::from_str(text).expect("manifest parses");
        let ids: Vec<&str> = manifest.modules.iter().map(|m| m.id.as_str()).collect();
        assert_eq!(ids, ["FotonixRogue", "FotonixGather"]);
        let gather = &manifest.modules[1];
        assert_eq!(gather.dependencies.len(), 1);
        assert_eq!(gather.dependencies[0].folder, "TrepDB");
        assert!(gather.files.iter().any(|f| f.ends_with("FotonixGather.toc")));
        // Modules without a dependencies field still parse (serde default).
        assert!(manifest.modules[0].dependencies.is_empty());
    }
}

fn main() -> eframe::Result<()> {
    let options = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default().with_inner_size([760.0, 560.0]),
        ..Default::default()
    };
    eframe::run_native(
        "Fotonix Manager",
        options,
        Box::new(|_cc| Ok(Box::new(App::new()))),
    )
}
