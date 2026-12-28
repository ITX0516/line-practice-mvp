//! Prints nodes of a kn5 whose names match a filter, with their world translation (dev tool).
//! Usage: cargo run --release --example kn5_nodes -- <file.kn5> [filter]

use std::path::Path;

fn main() {
    let file = std::env::args().nth(1).expect("file");
    let filter = std::env::args().nth(2).unwrap_or_default().to_ascii_lowercase();
    let kn5 = rustyac_content::kn5::Kn5::open(Path::new(&file)).expect("open");
    println!("{file}: {} nodes, {} materials", kn5.nodes.len(), kn5.materials.len());
    for (i, n) in kn5.nodes.iter().enumerate() {
        let name = n.name.to_string();
        let l = name.to_ascii_lowercase();
        let mesh = n.mesh.is_some();
        if !filter.is_empty() && !l.contains(&filter) && i > 0 {
            continue;
        }
        if filter.is_empty() && !mesh && i > 0 {
            continue;
        }
        let m = kn5.world_matrix(i);
        let mat = n.mesh.as_ref().and_then(|mi| kn5.materials.get(mi.material_id as usize)).map(|mm| mm.name.to_string()).unwrap_or_default();
        println!("  [{i:3}] {name:<32} mesh={mesh} pos=({:.2},{:.2},{:.2}) mat={mat}", m[3][0], m[3][1], m[3][2]);
    }
}
