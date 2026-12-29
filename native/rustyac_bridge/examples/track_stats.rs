//! Prints the physics-mesh statistics of an Assetto Corsa track folder (dev tool).
//! Usage: cargo run --release --example track_stats -- <track folder> [layout]

use std::path::Path;

fn main() {
    let folder = std::env::args().nth(1).expect("track folder");
    let config = std::env::args().nth(2).unwrap_or_default();
    let t0 = std::time::Instant::now();
    match rustyac_physics::track::load_track(Path::new(&folder), &config) {
        Ok((track, report)) => {
            println!("REPORT: {}", report.summary(&track).replace('\n', " | "));
            println!("loaded in {:.2?}: name={} config={}", t0.elapsed(), track.name, track.config);
            let mut verts = 0usize;
            let mut tris = 0usize;
            let mut by_key: std::collections::BTreeMap<String, (usize, usize, usize)> = Default::default();
            for (i, m) in track.world.meshes.iter().enumerate() {
                let v = m.data.mesh.vertices.len();
                let t = m.data.mesh.nb_tris as usize;
                verts += v;
                tris += t;
                let key = track.surfaces.get(i).map(|s| s.key.clone()).unwrap_or_default();
                let e = by_key.entry(key).or_default();
                e.0 += 1;
                e.1 += v;
                e.2 += t;
            }
            println!("meshes={} verts={} tris={}", track.world.meshes.len(), verts, tris);
            for (k, (n, v, t)) in &by_key {
                println!("  surface {:12} meshes={:4} verts={:7} tris={:7}", if k.is_empty() { "(default)" } else { k.as_str() }, n, v, t);
            }
            println!("ai_line={} length={:.1}m", track.ai_line().is_some(), track.length());
            for set in ["START", "PIT", "HOTLAP_START"] {
                if let Some((p, tail)) = track.spawn_pose(set, 0) {
                    println!("spawn {set}: pos=({:.1},{:.1},{:.1}) tail=({:.2},{:.2},{:.2})", p.x, p.y, p.z, tail.x, tail.y, tail.z);
                }
            }
            println!("spawn sets: {:?}", track.spawn_positions.keys().collect::<Vec<_>>());
        }
        Err(e) => println!("ERR {e}"),
    }
}
