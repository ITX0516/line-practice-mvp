//! Extracts the helper nodes (`AC_*`: spawn slots, timing gates, ...) of a track kn5 into a
//! tiny kn5 of Base nodes with their world matrices (dev tool). Used to build a compact
//! mobile track pack without the 400 MB visual model.
//! Usage: cargo run --release --example spa_helpers -- <src.kn5> <dst.kn5> [more src.kn5 ...]

use std::io::Write;
use std::path::Path;

fn w_u32(out: &mut Vec<u8>, v: u32) {
    out.extend_from_slice(&v.to_le_bytes());
}
fn w_i32(out: &mut Vec<u8>, v: i32) {
    out.extend_from_slice(&v.to_le_bytes());
}
fn w_str(out: &mut Vec<u8>, s: &[u8]) {
    w_i32(out, s.len() as i32);
    out.extend_from_slice(s);
}

fn main() {
    let mut args = std::env::args().skip(1);
    let dst = args.next().expect("dst.kn5");
    let srcs: Vec<String> = args.collect();
    let mut helpers: Vec<(Vec<u8>, rustyac_content::kn5::Matrix)> = Vec::new();
    for src in &srcs {
        let kn5 = rustyac_content::kn5::Kn5::open(Path::new(src)).expect("open src");
        let mut found = 0;
        for (i, n) in kn5.nodes.iter().enumerate() {
            if n.name.starts_with("AC_") {
                let m = kn5.world_matrix(i);
                helpers.push((n.name.as_bytes().to_vec(), m));
                found += 1;
            }
        }
        println!("{src}: {found} helper nodes");
    }
    let mut out: Vec<u8> = Vec::new();
    out.extend_from_slice(b"sc6969");
    w_u32(&mut out, 6); // version
    w_u32(&mut out, 0); // key
    w_i32(&mut out, 0); // textures
    w_i32(&mut out, 0); // materials
    // root node: class 0 (base, no matrix), name, children count, active
    w_i32(&mut out, 0);
    w_str(&mut out, b"helpers_root");
    w_i32(&mut out, helpers.len() as i32);
    out.push(1);
    for (name, m) in &helpers {
        w_i32(&mut out, 1); // Base with matrix
        w_str(&mut out, name);
        w_i32(&mut out, 0); // no children
        out.push(1); // active
        for row in m.iter() {
            for cell in row.iter() {
                out.extend_from_slice(&cell.to_le_bytes());
            }
        }
    }
    let mut f = std::fs::File::create(&dst).expect("create dst");
    f.write_all(&out).expect("write");
    println!("wrote {dst}: {} helper nodes, {} bytes", helpers.len(), out.len());
    for (name, _) in helpers.iter().take(12) {
        println!("  {}", String::from_utf8_lossy(name));
    }
}
