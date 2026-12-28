//! Orientation check against AC's own track data (dev tool):
//!  - is the pit lane on the driver's right or left at the START grid slot?
//!  - which way does the track turn at the first corner after the start (La Source)?
//!  - where is the track's right-hand side at the start, in AC coordinates?
//! Usage: cargo run --release --example track_orient -- <track folder>

use std::path::Path;
use rustyac_physics::vecmath::Vec3f;

fn cross(a: Vec3f, b: Vec3f) -> Vec3f {
    // left-handed "right = up x forward" used for AC's axes
    Vec3f::new(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
fn dot(a: Vec3f, b: Vec3f) -> f32 {
    a.x * b.x + a.y * b.y + a.z * b.z
}

fn main() {
    let folder = std::env::args().nth(1).expect("track folder");
    let (track, _) = rustyac_physics::track::load_track(Path::new(&folder), "").expect("load");
    let (start, tail) = track.spawn_pose("START", 0).expect("START");
    let forward = Vec3f::new(-tail.x, -tail.y, -tail.z);
    let up = Vec3f::new(0.0, 1.0, 0.0);
    let right = cross(up, forward);
    println!("START pos=({:.1},{:.1},{:.1}) forward=({:.2},{:.2},{:.2}) right=({:.2},{:.2},{:.2})", start.x, start.y, start.z, forward.x, forward.y, forward.z, right.x, right.y, right.z);
    for set in ["PIT", "START"] {
        if let Some((p, _)) = track.spawn_pose(set, 0) {
            let d = Vec3f::new(p.x - start.x, p.y - start.y, p.z - start.z);
            println!("{set} slot0 at ({:.1},{:.1},{:.1}): along forward {:.1} m, along right {:.1} m", p.x, p.y, p.z, dot(d, forward), dot(d, right));
        }
    }
    // AI line: heading change over the first ~250 m after the nearest point to START.
    if let Some(line) = track.ai_line() {
        let pts = &line.spline.points;
        let n = pts.len();
        let mut best = 0usize;
        let mut best_d = f32::MAX;
        for (i, p) in pts.iter().enumerate() {
            let pos = Vec3f::new(p.point[0], p.point[1], p.point[2]);
            let d = (pos.x - start.x).powi(2) + (pos.z - start.z).powi(2);
            if d < best_d {
                best_d = d;
                best = i;
            }
        }
        println!("ai line: {n} points, nearest to START is #{best} at ({:.1},{:.1})", pts[best].point[0], pts[best].point[2]);
        let mut acc = 0.0f32;
        let mut prev_dir = Vec3f::new(0.0, 0.0, 0.0);
        for k in 0..=300 {
            let i = (best + k * 2) % n;
            let j = (i + 1) % n;
            let dx = pts[j].point[0] - pts[i].point[0];
            let dz = pts[j].point[2] - pts[i].point[2];
            let dir = Vec3f::new(dx, 0.0, dz);
            if k > 0 && (prev_dir.x != 0.0 || prev_dir.z != 0.0) {
                // signed angle from prev_dir to dir about +Y: positive = toward +X side when heading +Z
                let c = prev_dir.x * dir.z - prev_dir.z * dir.x;
                acc += c;
            }
            prev_dir = dir;
            if k % 25 == 0 {
                let s = dot(Vec3f::new(pts[i].point[0] - start.x, 0.0, pts[i].point[2] - start.z), right);
                let f = dot(Vec3f::new(pts[i].point[0] - start.x, 0.0, pts[i].point[2] - start.z), forward);
                println!("  k={k:3} at ({:.0},{:.0}) along_fwd={:.0} right_side={:.0} heading=({:.2},{:.2}) turn_acc={:.2}", pts[i].point[0], pts[i].point[2], f, s, dir.x, dir.z, acc);
            }
        }
    }
}
