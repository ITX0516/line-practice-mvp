//! Prints every property and texture slot of the named materials of a kn5 (dev tool).
//! Usage: cargo run --release --example kn5_mat_detail -- <file.kn5> <material substring> [...]

use std::path::Path;

fn main() {
    let mut args = std::env::args().skip(1);
    let file = args.next().expect("file");
    let filters: Vec<String> = args.map(|s| s.to_ascii_lowercase()).collect();
    let kn5 = rustyac_content::kn5::Kn5::open(Path::new(&file)).expect("open");
    for m in &kn5.materials {
        let name = m.name.to_string().to_ascii_lowercase();
        if !filters.is_empty() && !filters.iter().any(|f| name.contains(f)) {
            continue;
        }
        println!("== material '{}' shader='{}' blend={} tested={} depth={}", m.name.to_string(), m.shader.to_string(), m.alpha_blend_mode, m.alpha_tested, m.depth_mode);
        for p in &m.properties {
            println!("   prop {:<22} v={:.3} v3=({:.2},{:.2},{:.2}) v4=({:.2},{:.2},{:.2},{:.2})", p.name.to_string(), p.value, p.value3[0], p.value3[1], p.value3[2], p.value4[0], p.value4[1], p.value4[2], p.value4[3]);
        }
        for t in &m.textures {
            let tex = kn5.texture(t.texture.as_bytes()).map(|e| e.size).unwrap_or(0);
            println!("   tex slot {:<3} {:<10} -> {:<24} ({} bytes)", t.slot, t.name.to_string(), t.texture.to_string(), tex);
        }
    }
}
