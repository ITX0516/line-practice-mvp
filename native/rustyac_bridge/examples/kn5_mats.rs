//! Lists the materials of a kn5 with their texture/alpha flags and triangle counts (dev tool).
//! Usage: cargo run --release --example kn5_mats -- <file.kn5>

use std::path::Path;

fn main() {
    for file in std::env::args().skip(1) {
        let kn5 = match rustyac_content::kn5::Kn5::open(Path::new(&file)) {
            Ok(k) => k,
            Err(e) => {
                println!("{file}: ERR {e}");
                continue;
            }
        };
        let mut tris = vec![0u64; kn5.materials.len()];
        for n in &kn5.nodes {
            if let Some(m) = &n.mesh {
                if let Some(t) = tris.get_mut(m.material_id as usize) {
                    *t += (m.index_count / 3) as u64;
                }
            }
        }
        println!("== {file}");
        for (i, m) in kn5.materials.iter().enumerate() {
            let tex = m.diffuse().map(|d| d.to_string()).unwrap_or_default();
            println!(
                "  [{i:3}] {:<28} shader={:<20} blend={} tested={} depth={} tex='{}' tris={}",
                m.name.to_string(),
                m.shader.to_string(),
                m.alpha_blend_mode,
                m.alpha_tested,
                m.depth_mode,
                tex,
                tris[i]
            );
        }
    }
}
