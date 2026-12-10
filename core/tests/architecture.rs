use std::{
    fs,
    path::{Path, PathBuf},
};
use syn::{UseTree, visit::Visit};
fn sources(path: &Path) -> Vec<PathBuf> {
    let mut files = Vec::new();
    for entry in fs::read_dir(path).unwrap() {
        let path = entry.unwrap().path();
        if path.is_dir() {
            files.extend(sources(&path));
        } else if path.extension().is_some_and(|extension| extension == "rs") {
            files.push(path);
        }
    }
    files
}
fn paths(tree: &UseTree, prefix: String, imports: &mut Vec<String>) {
    match tree {
        UseTree::Path(path) => paths(&path.tree, format!("{prefix}{}::", path.ident), imports),
        UseTree::Group(group) => {
            for tree in &group.items {
                paths(tree, prefix.clone(), imports);
            }
        }
        UseTree::Name(name) => imports.push(format!("{prefix}{}", name.ident)),
        UseTree::Rename(name) => imports.push(format!("{prefix}{}", name.ident)),
        UseTree::Glob(_) => imports.push(prefix),
    }
}
#[derive(Default)]
struct Imports(Vec<String>);
impl<'ast> Visit<'ast> for Imports {
    fn visit_item_use(&mut self, item: &'ast syn::ItemUse) {
        paths(&item.tree, String::new(), &mut self.0);
    }
    fn visit_path(&mut self, path: &'ast syn::Path) {
        self.0.push(
            path.segments
                .iter()
                .map(|segment| segment.ident.to_string())
                .collect::<Vec<_>>()
                .join("::"),
        );
        syn::visit::visit_path(self, path);
    }
}
fn allowed(source: &str, target: &str) -> bool {
    let target: Vec<_> = target.split("::").collect();
    if target[0] != "crate" {
        return !matches!(source, "runtime" | "agents" | "models")
            || !matches!(target[0], "axum" | "reqwest" | "ort" | "hound");
    }
    let layer = target.get(1).copied().unwrap_or("");
    if matches!(layer, "error") || source == layer {
        return true;
    }
    match source {
        "core" | "runtime" | "models" => false,
        "agents" => {
            matches!(layer, "runtime" | "models" | "speech") && !target.contains(&"adapters")
        }
        "speech" => matches!(layer, "core" | "runtime" | "models" | "artifacts"),
        "artifacts" => false,
        "api" => matches!(layer, "core" | "bootstrap"),
        "bootstrap" | "cli" => true,
        _ => false,
    }
}
#[test]
fn dependencies_preserve_layer_boundaries() {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("src");
    let mut violations = Vec::new();
    for file in sources(&root) {
        let relative = file.strip_prefix(&root).unwrap();
        if relative.components().count() == 1 {
            continue;
        }
        let layer = relative
            .components()
            .next()
            .unwrap()
            .as_os_str()
            .to_str()
            .unwrap();
        let tree = syn::parse_file(&fs::read_to_string(&file).unwrap()).unwrap();
        let mut imports = Imports::default();
        imports.visit_file(&tree);
        violations.extend(
            imports
                .0
                .into_iter()
                .filter(|target| !allowed(layer, target))
                .map(|target| format!("{} -> {target}", relative.display())),
        );
    }
    assert!(violations.is_empty(), "{}", violations.join("\n"));
}
#[test]
fn checks_reject_inverted_dependencies() {
    for (source, target) in [
        ("runtime", "crate::agents::registry"),
        ("models", "crate::speech::contracts"),
        ("agents", "crate::bootstrap::application"),
        ("agents", "crate::speech::adapters::gigaam"),
        ("runtime", "reqwest::Client"),
    ] {
        assert!(!allowed(source, target));
    }
}
