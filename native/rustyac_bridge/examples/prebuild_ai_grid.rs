//! Rebuilds a track's `ai/fast_lane.ai` with its lookup grid stored (version 7).
//!
//! AC's Spa ships a version 7 line without the lookup grid, so every load has to build it
//! (`InterpolatingSpline::build_grid`: a 10 m cell over the whole bounding box, each cell
//! scanning every point). That is ~6 s on a desktop and minutes on a phone. This tool loads
//! the track once on the desktop, lets rustyAC build the grid and writes the line back with
//! the grid inside (`AiSpline::to_bytes`), so the phone only parses it.
//!
//! Usage: cargo run --release --example prebuild_ai_grid -- <track folder>

use std::path::Path;

fn main() {
    let folder = std::env::args().nth(1).expect("track folder");
    let folder = Path::new(&folder);
    let t0 = std::time::Instant::now();
    let (track, _report) = match rustyac_physics::track::load_track(folder, "") {
        Ok(v) => v,
        Err(e) => {
            eprintln!("ERR {e}");
            std::process::exit(1);
        }
    };
    let Some(spline) = track.ai_spline.as_ref() else {
        eprintln!("ERR: the track has no AI line");
        std::process::exit(1);
    };
    println!(
        "loaded in {:.2?}: {} points, grid_data={}, grid_built={}",
        t0.elapsed(),
        spline.point_count(),
        spline.spline.grid_data.is_some(),
        spline.grid_built
    );
    let bytes = spline.to_bytes();
    let out = folder.join("ai").join("fast_lane.ai");
    if let Err(e) = std::fs::write(&out, &bytes) {
        eprintln!("ERR writing {}: {e}", out.display());
        std::process::exit(1);
    }
    println!("wrote {} ({} bytes, was {})", out.display(), bytes.len(), std::fs::metadata(&out).map(|m| m.len()).unwrap_or(0));
    // Reload to confirm the grid is read from the file and the load is fast.
    let t1 = std::time::Instant::now();
    match rustyac_physics::track::load_track(folder, "") {
        Ok((track, report)) => println!(
            "reload in {:.2?}: grid_built={} grid_data={} report_seconds={:.2}",
            t1.elapsed(),
            track.ai_spline.as_ref().map(|s| s.grid_built).unwrap_or(false),
            track.ai_spline.as_ref().map(|s| s.spline.grid_data.is_some()).unwrap_or(false),
            report.seconds_total
        ),
        Err(e) => eprintln!("ERR reload: {e}"),
    }
}
