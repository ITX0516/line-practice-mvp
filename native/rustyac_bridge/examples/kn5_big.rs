//! Lists the largest mesh nodes of a kn5 (by bounding radius) with their material (dev tool).
//! Usage: cargo run --release --example kn5_big -- <file.kn5> [min_radius]

use std::path::Path;

fn main() {
    let file = std::env::args().nth(1).expect("file");
    let min_r: f32 = std::env::args().nth(2).and_then(|s| s.parse().ok()).unwrap_or(80.0);
    let kn5 = rustyac_content::kn5::Kn5::open(Path::new(&file)).expect("open");
    let mut rows: Vec<(f32, String, String, u32, u32, [f32; 3], bool)> = Vec::new();
    for n in &kn5.nodes {
        if let Some(m) = &n.mesh {
            if m.bounding_radius >= min_r {
                let mat = kn5.materials.get(m.material_id as usize).map(|mm| mm.name.to_string()).unwrap_or_default();
                let shader = kn5.materials.get(m.material_id as usize).map(|mm| mm.shader.to_string()).unwrap_or_default();
                rows.push((m.bounding_radius, n.name.to_string(), format!("{mat}/{shader}"), m.vertex_count, m.index_count / 3, m.bounding_centre, m.is_renderable));
            }
        }
    }
    rows.sort_by(|a, b| b.0.partial_cmp(&a.0).unwrap());
    println!("{file}: {} meshes with radius >= {min_r} m", rows.len());
    for (r, name, mat, vc, tc, c, renderable) in rows.iter().take(40) {
        println!("  r={r:7.1} centre=({:7.1},{:7.1},{:7.1}) tris={tc:7} renderable={renderable} {name}  [{mat}]", c[0], c[1], c[2]);
    }
}
