//! Prints the visual-mesh statistics of a kn5 file (dev tool): nodes, meshes, vertices,
//! triangles, materials, textures and their image formats.
//! Usage: cargo run --release --example kn5_stats -- <file.kn5> [...]

use std::collections::BTreeMap;
use std::path::Path;

fn main() {
    for file in std::env::args().skip(1) {
        let t0 = std::time::Instant::now();
        let kn5 = match rustyac_content::kn5::Kn5::open(Path::new(&file)) {
            Ok(k) => k,
            Err(e) => {
                println!("{file}: ERR {e}");
                continue;
            }
        };
        let open_ms = t0.elapsed().as_millis();
        let mut meshes = 0usize;
        let mut verts = 0u64;
        let mut tris = 0u64;
        let mut skinned = 0usize;
        let mut hidden = 0usize;
        for n in &kn5.nodes {
            if let Some(m) = &n.mesh {
                meshes += 1;
                verts += m.vertex_count as u64;
                tris += (m.index_count / 3) as u64;
                if n.class == rustyac_content::kn5::NodeClass::SkinnedMesh {
                    skinned += 1;
                }
                if !n.active || !m.is_visible {
                    hidden += 1;
                }
            }
        }
        let mut reader = kn5.reader().expect("reader");
        let mut fmts: BTreeMap<String, (usize, u64)> = BTreeMap::new();
        for tex in &kn5.textures {
            let head = reader.texture_head(tex, 128).unwrap_or_default();
            let fmt = if head.len() >= 4 && &head[0..4] == b"DDS " {
                if head.len() >= 88 {
                    let fourcc = String::from_utf8_lossy(&head[84..88]).to_string();
                    format!("DDS:{fourcc}")
                } else {
                    "DDS:?".to_string()
                }
            } else if head.len() >= 8 && &head[0..8] == b"\x89PNG\r\n\x1a\n" {
                "PNG".to_string()
            } else if head.len() >= 2 && &head[0..2] == b"\xff\xd8" {
                "JPG".to_string()
            } else {
                format!("?{:02x?}", &head[..head.len().min(4)])
            };
            let e = fmts.entry(fmt).or_default();
            e.0 += 1;
            e.1 += tex.size as u64;
        }
        let tex_bytes: u64 = kn5.textures.iter().map(|t| t.size as u64).sum();
        println!("== {file}");
        println!("  open={open_ms}ms version={} nodes={} meshes={} skinned={} hidden={} verts={verts} tris={tris}", kn5.version, kn5.nodes.len(), meshes, skinned, hidden);
        println!("  materials={} textures={} tex_bytes={:.1}MB", kn5.materials.len(), kn5.textures.len(), tex_bytes as f64 / 1e6);
        for (f, (n, b)) in &fmts {
            println!("    {f:12} x{n} {:.1}MB", *b as f64 / 1e6);
        }
    }
}
