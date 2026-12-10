use crate::error::{CoreError, ErrorCode, Result};
use serde::Deserialize;
use std::{
    collections::{HashMap, HashSet},
    io::Read,
    path::PathBuf,
};
#[derive(Deserialize)]
struct Metadata {
    packages: Vec<Package>,
    resolve: Resolution,
}
#[derive(Deserialize)]
struct Package {
    id: String,
    name: String,
    version: String,
    license: Option<String>,
    license_file: Option<PathBuf>,
    manifest_path: PathBuf,
}
#[derive(Deserialize)]
struct Resolution {
    root: String,
    nodes: Vec<Node>,
}
#[derive(Deserialize)]
struct Node {
    id: String,
    deps: Vec<Dependency>,
}
#[derive(Deserialize)]
struct Dependency {
    pkg: String,
    dep_kinds: Vec<DependencyKind>,
}
#[derive(Deserialize)]
struct DependencyKind {
    kind: Option<DependencyRole>,
}
#[derive(Deserialize)]
#[serde(rename_all = "lowercase")]
enum DependencyRole {
    Build,
    Dev,
}

impl Resolution {
    fn build_dependencies(&self) -> HashSet<&str> {
        let nodes: HashMap<_, _> = self
            .nodes
            .iter()
            .map(|node| (node.id.as_str(), node))
            .collect();
        let mut pending = vec![self.root.as_str()];
        let mut included = HashSet::new();
        while let Some(id) = pending.pop() {
            if !included.insert(id) {
                continue;
            }
            if let Some(node) = nodes.get(id) {
                pending.extend(
                    node.deps
                        .iter()
                        .filter(|dependency| {
                            dependency
                                .dep_kinds
                                .iter()
                                .any(|kind| matches!(kind.kind, None | Some(DependencyRole::Build)))
                        })
                        .map(|dependency| dependency.pkg.as_str()),
                );
            }
        }
        included
    }
}
impl Package {
    fn license_documents(&self) -> Result<Vec<PathBuf>> {
        let root = self
            .manifest_path
            .parent()
            .ok_or_else(|| CoreError::new(ErrorCode::Configuration, "Нет каталога зависимости"))?;
        let mut documents = Vec::new();
        if let Some(path) = &self.license_file {
            documents.push(if path.is_absolute() {
                path.clone()
            } else {
                root.join(path)
            });
        }
        for entry in std::fs::read_dir(root).map_err(|e| {
            CoreError::caused_by(ErrorCode::Configuration, "Не удалось прочитать лицензии", e)
        })? {
            let entry = entry.map_err(|e| {
                CoreError::caused_by(ErrorCode::Configuration, "Не удалось прочитать лицензию", e)
            })?;
            let name = entry.file_name().to_string_lossy().to_ascii_lowercase();
            if entry.path().is_file()
                && (name.contains("license")
                    || name.starts_with("copying")
                    || name.starts_with("copyright")
                    || name.starts_with("notice"))
            {
                documents.push(entry.path());
            }
        }
        documents.sort();
        documents.dedup();
        if documents.is_empty() {
            return Err(CoreError::new(
                ErrorCode::Configuration,
                format!("Отсутствует текст лицензии {} {}", self.name, self.version),
            ));
        }
        Ok(documents)
    }
}
pub fn collect() -> Result<String> {
    let mut input = Vec::new();
    std::io::stdin()
        .take(32 * 1024 * 1024)
        .read_to_end(&mut input)
        .map_err(|e| {
            CoreError::caused_by(
                ErrorCode::Configuration,
                "Не удалось прочитать Cargo metadata",
                e,
            )
        })?;
    let mut metadata: Metadata = serde_json::from_slice(&input).map_err(|e| {
        CoreError::caused_by(ErrorCode::Configuration, "Некорректный Cargo metadata", e)
    })?;
    metadata.packages.sort_by(|a, b| a.name.cmp(&b.name));
    let mut output = String::new();
    let included = metadata.resolve.build_dependencies();
    for package in metadata
        .packages
        .iter()
        .filter(|package| included.contains(package.id.as_str()))
    {
        let documents = package.license_documents()?;
        output.push_str(&format!(
            "\n## {} {} ({})\n",
            package.name,
            package.version,
            package.license.as_deref().unwrap_or("license-file")
        ));
        for path in documents {
            let text = std::fs::read_to_string(path).map_err(|e| {
                CoreError::caused_by(
                    ErrorCode::Configuration,
                    "Не удалось прочитать текст лицензии",
                    e,
                )
            })?;
            output.push_str(&text);
            output.push('\n');
        }
    }
    Ok(output)
}
