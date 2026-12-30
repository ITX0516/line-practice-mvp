// SPDX-License-Identifier: GPL-3.0-or-later
//! `RustyACCar`: a Godot `Node3D` whose motion is computed by rustyAC's Vanilla
//! (Assetto Corsa 1:1) car physics.
//!
//! Godot keeps its default 60 Hz `_physics_process`; the GDScript owner calls
//! [`RustyACCar::advance`] every physics tick and the node runs AC's 3 ms steps
//! (333.33 Hz) from an accumulator. Rendering interpolates between the last two
//! physics steps with [`RustyACCar::sample_transform`].
//!
//! Two kinds of ground:
//! * no track loaded: the flat test plane with an elliptical asphalt ring
//!   ([`OvalGround`], same ellipse as `scripts/track_builder.gd`), grass off the ring;
//! * a track loaded with [`RustyACCar::load_track`]: rustyAC's own `Track` (physics
//!   meshes, surfaces, walls, timing lines) as the ground and as the car's collision
//!   world; [`RustyACCar::build_track_visual`] turns the same physics meshes into
//!   Godot meshes, coloured by surface, so what you see is exactly what you drive on.
//!
//! rustyAC needs an Assetto Corsa car data folder (`car.ini`, `tyres.ini`,
//! `drivetrain.ini`, ...) and, for a real track, the track's folder. Both are read
//! from the user's own AC install and are never bundled with this project.

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicU32, Ordering};

use godot::builtin::{
    Basis, Color, GString, PackedByteArray, PackedInt32Array, PackedVector2Array, PackedVector3Array, Quaternion, StringName,
    Transform3D, VarArray, VarDictionary, Variant, Vector2, Vector3,
};
use godot::classes::base_material_3d::{CullMode, ShadingMode, TextureFilter, TextureParam, Transparency};
use godot::classes::mesh::PrimitiveType;
use godot::classes::{ArrayMesh, Image, ImageTexture, MeshInstance3D, Node, Node3D, StandardMaterial3D};
use godot::obj::NewGd;
use godot::prelude::*;

use rustyac_physics::car::vanilla_car::{ScriptedDevice, VanillaCar};
use rustyac_physics::car::ChassisEnvironment;
use rustyac_physics::data::ini::IniReader;
use rustyac_physics::track::Track;
use rustyac_physics::tyre::{RayCastResult, RayTrackCollisionProvider, SurfaceDef};
use rustyac_physics::vecmath::{Mat44f, Vec3f};

mod kn5_import;

/// AC's physics step, s (333.33 Hz), as rustyAC's `DT`.
const DT: f32 = 0.003;
/// The physics clock advances 3 ms per step.
const DT_MS: f64 = 3.0;
/// The game's spawn sequence: rest on the wheels, up-shift pulse to first gear, settle.
const SPAWN_REST_STEPS: u32 = 400;
const SPAWN_SHIFT_STEPS: u32 = 10;
const SPAWN_SETTLE_STEPS: u32 = 60;
/// A frame longer than this is treated as this long (spiral-of-death guard).
const MAX_FRAME_DELTA: f64 = 0.25;
/// Most AC steps run in one `advance` call.
const MAX_STEPS_PER_FRAME: u32 = 32;
const RAND_SEED: u32 = 0x5EED;
/// Steering wheel speed for touch/keyboard input, normalized units per second.
const STEER_SPEED: f32 = 3.5;
const STEER_RETURN_SPEED: f32 = 7.0;

/// AC axes (checked on AC's own kn5: `WHEEL_LF` sits at +X, front wheels at +Z):
/// +X = the car's LEFT, +Y up, +Z forward. Godot: +X right, +Y up, -Z forward.
/// So both X and Z flip: a 180-degree turn about Y (a proper rotation, no mirror).
fn ac_to_godot_pos(p: Vec3f) -> Vector3 {
    Vector3::new(-p.x, p.y, -p.z)
}

/// AC body matrix (row 0..2 = the body's x/y/z axes in world space) -> Godot basis.
/// World and local axes both flip X and Z (AC's left is Godot's -X, AC's forward is
/// Godot's -Z), so column j = G(M * G_local e_j) with G(x, y, z) = (-x, y, -z).
fn ac_to_godot_basis(m: &Mat44f) -> Basis {
    let g = |i: usize| Vector3::new(-m.m[i][0], m.m[i][1], -m.m[i][2]);
    Basis::from_cols(-g(0), g(1), -g(2))
}

fn godot_to_ac_pos(p: Vector3) -> Vec3f {
    Vec3f::new(-p.x, p.y, -p.z)
}

/// `<root>/content/cars/<model>/data` -> `<root>` (for the car's `collider.kn5`).
fn ac_root_of(data_path: &str) -> Option<PathBuf> {
    let p = Path::new(data_path);
    let root = p.parent()?.parent()?.parent()?.parent()?;
    root.join("content").is_dir().then(|| root.to_path_buf())
}

/// The road under the wheels for the flat box track: a plane at y = 0 with an elliptical
/// asphalt ring (same ellipse as `scripts/track_builder.gd`). Off the ring the surface is
/// grass: less grip and some drag, as AC's `surfaces.ini` surfaces do. Like AC's ray cast,
/// it is AC's own `RayTrackCollisionProvider` the tyres ask every step.
#[derive(Clone, Copy)]
struct OvalGround {
    radius_x: f32,
    radius_z: f32,
    half_width: f32,
}

impl OvalGround {
    /// Signed distance (m) from the ring's centre line: 0 on the ellipse, negative inside.
    fn ring_offset(&self, x: f32, z: f32) -> f32 {
        let (a, b) = (self.radius_x.max(1e-3), self.radius_z.max(1e-3));
        if (a - b).abs() < 1e-3 {
            return (x * x + z * z).sqrt() - a;
        }
        let f = (x / a) * (x / a) + (z / b) * (z / b) - 1.0;
        let grad = 2.0 * ((x / (a * a)).powi(2) + (z / (b * b)).powi(2)).sqrt();
        if grad > 1e-6 { f / grad } else { -b.min(a) }
    }

    fn on_track(&self, x: f32, z: f32) -> bool {
        self.ring_offset(x, z).abs() <= self.half_width
    }
}

impl RayTrackCollisionProvider for OvalGround {
    fn ray_cast(&self, org: &Vec3f, _dir: &Vec3f, _length: f32) -> Option<RayCastResult> {
        // Straight down from `org`, 3 m long, as the test rig's flat ground.
        if org.y < 0.0 || org.y > 3.0 {
            return None;
        }
        let mut surface = SurfaceDef::default();
        if !self.on_track(org.x, org.z) {
            // Assetto Corsa's shipped [GRASS] surface (system/data/surfaces.ini):
            // FRICTION=0.6, DIRT_ADDITIVE=1, IS_VALID_TRACK=0, SIN_HEIGHT=0.03,
            // SIN_LENGTH=0.5, VIBRATION_GAIN=0.2, VIBRATION_LENGTH=0.6.
            surface.grip_mod = 0.6;
            surface.dirt_additive_k = 1.0;
            surface.is_valid_track = false;
            surface.sin_height = 0.03;
            surface.sin_length = 0.5;
            surface.vibration_gain = 0.2;
            surface.vibration_length = 0.6;
        }
        Some(RayCastResult {
            surface_def: surface,
            pos: Vec3f::new(org.x, 0.0, org.z),
            normal: Vec3f::new(0.0, 1.0, 0.0),
        })
    }
}

/// One rustyAC car plus the fixed-step accumulator and the interpolation poses.
struct Sim {
    car: VanillaCar<ScriptedDevice>,
    /// The flat oval ground, or `None` when the car drives on a loaded track.
    ground: Option<OvalGround>,
    /// Steps run since the car was built.
    steps: u64,
    /// Physics clock (ms) when the car was built; step `n` is stamped `start_ms + n * 3`.
    start_ms: f64,
    /// Seconds of simulation not yet consumed by a step.
    accumulator: f64,
    /// Pose of the step before the latest one, Godot space.
    prev_pos: Vector3,
    prev_rot: Quaternion,
    /// Pose of the latest step, Godot space.
    curr_pos: Vector3,
    curr_rot: Quaternion,
    /// Driver input: what the player asks for.
    steer_target: f32,
    steer: f32,
    gas: f32,
    brake: f32,
    handbrake: f32,
    shift_up: bool,
    shift_down: bool,
    /// Analog (pad) steering: the stick value, before the gamepad assist.
    steer_raw: f32,
    analog_mode: bool,
    /// Touch wheel (iOS port's touch layer): direct steering, no ramp and no pad assist.
    touch_mode: bool,
    /// Gamepad steering assist: speed-sensitive lock, understeer limit, auto countersteer.
    assist: bool,
    /// Speed-sensitivity of the lock: factor = 1 / (1 + v * k). 0 = no speed sensitivity.
    steer_sens_k: f32,
}

impl Sim {
    fn new(mut car: VanillaCar<ScriptedDevice>, ground: Option<OvalGround>) -> Sim {
        // No clutch pedal on a phone or pad: the game's own automatic clutch.
        car.car.autoclutch.use_auto_on_start = true;
        car.car.autoclutch.use_auto_on_change = true;
        car.car.auto_shifter.is_active = true;
        Sim {
            car,
            ground,
            steps: 0,
            start_ms: 0.0,
            accumulator: 0.0,
            prev_pos: Vector3::ZERO,
            prev_rot: Quaternion::IDENTITY,
            curr_pos: Vector3::ZERO,
            curr_rot: Quaternion::IDENTITY,
            steer_target: 0.0,
            steer: 0.0,
            gas: 0.0,
            brake: 0.0,
            handbrake: 0.0,
            shift_up: false,
            shift_down: false,
            steer_raw: 0.0,
            analog_mode: false,
            touch_mode: false,
            assist: true,
            steer_sens_k: 0.031,
        }
    }

    /// Gamepad steering assist, AGA-style, computed from the car's own tyre state every step:
    /// 1) speed-sensitive lock: full stick is full lock at standstill and less at speed, so
    ///    the stick keeps resolution in fast corners;
    /// 2) understeer limit: when the front tyres are past peak slip the command is eased so
    ///    they can bite again;
    /// 3) oversteer: when the rear tyres slide more than the front, opposite lock is added
    ///    in proportion to the yaw rate, so a slide can be caught with the stick centred.
    fn assist_steer(&self) -> f32 {
        let chassis = &self.car.car;
        let raw = self.steer_raw.clamp(-1.0, 1.0);
        let v = chassis.speed.max(0.0);
        let speed_factor = (1.0 / (1.0 + v * self.steer_sens_k)).clamp(0.28, 1.0);
        let mut s = raw * speed_factor;
        let front_slip = chassis.tyres[0].status.slip_angle_rad.abs().max(chassis.tyres[1].status.slip_angle_rad.abs());
        let front_nd = chassis.tyres[0].status.nd_slip.abs().max(chassis.tyres[1].status.nd_slip.abs());
        let under = ((front_slip - 0.14) * 4.0).max((front_nd - 1.0) * 1.5).clamp(0.0, 1.0);
        s *= 1.0 - 0.55 * under;
        let rear_slip = chassis.tyres[2].status.slip_angle_rad.abs().max(chassis.tyres[3].status.slip_angle_rad.abs());
        let r_y = chassis.core.get_local_angular_velocity(chassis.body).y;
        let oversteer = (rear_slip - front_slip - 0.03).max(0.0);
        if oversteer > 0.0 && v > 3.0 {
            let gate = (oversteer / 0.06).clamp(0.0, 1.0);
            let counter = -r_y.signum() * ((r_y.abs() * 0.30 + oversteer * 2.2) * gate).clamp(0.0, 0.75);
            s = (s + counter).clamp(-1.0, 1.0);
        }
        s.clamp(-1.0, 1.0)
    }

    /// Reads the rigid body's pose in Godot space.
    fn pose(&self) -> (Vector3, Quaternion) {
        let chassis = &self.car.car;
        let pos = ac_to_godot_pos(chassis.core.get_position(chassis.body));
        let basis = ac_to_godot_basis(&chassis.core.get_world_matrix(chassis.body));
        (pos, basis.get_quaternion().normalized())
    }

    fn sync_pose_now(&mut self) {
        let (p, r) = self.pose();
        self.prev_pos = p;
        self.prev_rot = r;
        self.curr_pos = p;
        self.curr_rot = r;
    }

    /// Puts the car on the road at a Godot position, facing the Godot yaw (rad).
    fn place(&mut self, godot_pos: Vector3, yaw: f32) {
        let (sin, cos) = yaw.sin_cos();
        // Godot forward (-Z) turned by yaw about +Y.
        let forward_g = Vector3::new(-sin, 0.0, -cos);
        // Back to AC axes (G: flip X and Z); `force_rotation` wants the tail direction.
        let forward_ac = Vec3f::new(-forward_g.x, 0.0, -forward_g.z);
        let tail = Vec3f::new(-forward_ac.x, 0.0, -forward_ac.z);
        self.car.car.force_rotation(&tail);
        self.car.car.force_position(&godot_to_ac_pos(godot_pos));
        // A reset repairs the car like a pit-stop repair: body and suspension damage, engine
        // (force_position already reset the drivetrain, brakes and tyres, flat spots included).
        self.car.car.set_damage_level(0.0);
        self.car.car.reset_suspension_damage_level();
        if let Some(drivetrain) = self.car.car.drivetrain.as_mut() {
            drivetrain.engine_mut().reset();
        }
        let _ = self.car.car.session_start();
        self.car.car.reset_collisions_for_new_session();
        self.accumulator = 0.0;
        self.steer = 0.0;
        self.steer_target = 0.0;
        self.gas = 0.0;
        self.brake = 0.0;
        self.handbrake = 0.0;
    }

    /// One AC step. `clutch` 1 = pedal released (engaged), 0 = pedal pressed.
    #[allow(clippy::too_many_arguments)]
    fn step_with(&mut self, gas: f32, brake: f32, steer: f32, handbrake: f32, gear_up: bool, gear_dn: bool, clutch: f32) {
        {
            let c = &mut self.car.device.controls;
            c.gas = gas.clamp(0.0, 1.0);
            c.brake = brake.clamp(0.0, 1.0);
            // AC's `steer` is +1 = the car's right (as its doc says); the bridge's API is
            // +1 = right too, so the sign passes through unchanged.
            c.steer = steer.clamp(-1.0, 1.0);
            c.hand_brake = handbrake.clamp(0.0, 1.0);
            c.gear_up = gear_up;
            c.gear_dn = gear_dn;
            c.clutch = clutch;
            c.requested_gear_index = -1;
        }
        self.steps += 1;
        let time = self.start_ms + self.steps as f64 * DT_MS;
        self.car.step(DT, time);
    }

    /// The game's spawn sequence, run unpaced right after the car is placed: 400 steps
    /// resting on the wheels, a 10-step up-shift pulse into first gear, 60 steps settle.
    fn run_spawn(&mut self) {
        let total = SPAWN_REST_STEPS + SPAWN_SHIFT_STEPS + SPAWN_SETTLE_STEPS;
        for i in 0..total {
            let gear_up = (SPAWN_REST_STEPS..SPAWN_REST_STEPS + SPAWN_SHIFT_STEPS).contains(&i);
            self.step_with(0.0, 0.0, 0.0, 0.0, gear_up, false, 1.0);
        }
        self.accumulator = 0.0;
        self.sync_pose_now();
    }

    /// Accumulates `delta` seconds and runs as many 3 ms steps as fit.
    fn advance(&mut self, delta: f64) -> u32 {
        self.accumulator += delta.clamp(0.0, MAX_FRAME_DELTA);
        let mut ran = 0u32;
        while self.accumulator >= DT as f64 && ran < MAX_STEPS_PER_FRAME {
            if self.analog_mode {
                // Pad stick: linear, or through the gamepad assist. Touch wheel: as given.
                self.steer = if self.touch_mode {
                    self.steer_raw
                } else if self.assist {
                    self.assist_steer()
                } else {
                    self.steer_raw
                };
            } else {
                // Touch/keyboard: ramps toward the target like AC's keyboard device; centers faster.
                let rate = if self.steer_target.abs() < self.steer.abs() { STEER_RETURN_SPEED } else { STEER_SPEED };
                let step = rate * DT;
                self.steer = if self.steer < self.steer_target {
                    (self.steer + step).min(self.steer_target)
                } else {
                    (self.steer - step).max(self.steer_target)
                };
            }
            let (gas, brake, steer, handbrake, up, down) = (self.gas, self.brake, self.steer, self.handbrake, self.shift_up, self.shift_down);
            self.step_with(gas, brake, steer, handbrake, up, down, 1.0);
            self.accumulator -= DT as f64;
            ran += 1;
        }
        if ran == MAX_STEPS_PER_FRAME {
            // Drop whatever backlog is left instead of building up latency.
            self.accumulator = self.accumulator.min(DT as f64 * 0.999);
        }
        if ran > 0 {
            self.prev_pos = self.curr_pos;
            self.prev_rot = self.curr_rot;
            let (p, r) = self.pose();
            self.curr_pos = p;
            self.curr_rot = r;
        }
        ran
    }

    /// Render pose between the last two physics steps.
    fn sample(&self) -> Transform3D {
        let alpha = (self.accumulator / DT as f64).clamp(0.0, 1.0) as f32;
        let origin = self.prev_pos.lerp(self.curr_pos, alpha);
        let rot = self.prev_rot.slerp(self.curr_rot, alpha);
        Transform3D { basis: Basis::from_quaternion(rot), origin }
    }
}

/// Albedo for a track surface key (rustyAC's `TrackSurface::key`, from the track's
/// `surfaces.ini`): asphalt grey, kerbs red, grass green, walls concrete, ...
fn surface_color(key: &str) -> Color {
    let k = key.to_ascii_uppercase();
    if k.contains("BLUE") {
        Color::from_rgb(0.24, 0.38, 0.68)
    } else if k.contains("GREEN") && k.starts_with("ASPH") {
        Color::from_rgb(0.22, 0.52, 0.30)
    } else if k.contains("RED") && k.starts_with("ASPH") {
        Color::from_rgb(0.68, 0.22, 0.22)
    } else if k.contains("VIOLET") {
        Color::from_rgb(0.52, 0.32, 0.66)
    } else if k.starts_with("ASPH") || k.contains("ROAD") || k.contains("PIT") {
        Color::from_rgb(0.30, 0.31, 0.34)
    } else if k.contains("KERB") || k.contains("CURB") {
        Color::from_rgb(0.82, 0.22, 0.18)
    } else if k.contains("GRASS") || k.starts_with("GRS") {
        Color::from_rgb(0.24, 0.47, 0.20)
    } else if k.contains("SAND") || k.contains("DIRT") {
        Color::from_rgb(0.70, 0.62, 0.45)
    } else if k.contains("WALL") || k.contains("CONCR") || k.contains("BLOCK") || k.contains("OUT") || k.contains("CRP") {
        Color::from_rgb(0.54, 0.55, 0.58)
    } else if k.contains("CARPET") {
        Color::from_rgb(0.32, 0.38, 0.54)
    } else if k.contains("GRILLE") || k.contains("GUTTER") {
        Color::from_rgb(0.40, 0.40, 0.43)
    } else {
        Color::from_rgb(0.42, 0.43, 0.46)
    }
}

/// The track's own ground (`TrackGround`) plus a fallback floor at the last height the
/// tyres stood on: if the car leaves the physics meshes (a gap in the barriers, the edge of
/// the track) it lands on grass-like ground instead of falling out of the world. The car
/// never falls into the void; getting back on the track is the player's RESET.
struct SafeTrackGround {
    track: Arc<Track>,
    last_y: AtomicU32,
    grass: SurfaceDef,
}

impl SafeTrackGround {
    fn new(track: Arc<Track>) -> SafeTrackGround {
        let mut grass = SurfaceDef::default();
        grass.grip_mod = 0.6;
        grass.is_valid_track = false;
        grass.damping = 0.2;
        grass.collision_category = 1;
        SafeTrackGround { track, last_y: AtomicU32::new(f32::NAN.to_bits()), grass }
    }

    fn floor_y(&self) -> f32 {
        let bits = self.last_y.load(Ordering::Relaxed);
        if bits == f32::NAN.to_bits() { 0.0 } else { f32::from_bits(bits) }
    }
}

impl RayTrackCollisionProvider for SafeTrackGround {
    fn ray_cast(&self, org: &Vec3f, dir: &Vec3f, length: f32) -> Option<RayCastResult> {
        if let Some(hit) = self.track.ray_cast(org, dir, length) {
            self.last_y.store(hit.pos.y.to_bits(), Ordering::Relaxed);
            return Some(hit);
        }
        if dir.y < -1e-4 {
            let floor = self.floor_y();
            let t = (org.y - floor) / (-dir.y);
            if t >= 0.0 && t <= length {
                return Some(RayCastResult {
                    surface_def: self.grass,
                    pos: Vec3f::new(org.x + dir.x * t, floor, org.z + dir.z * t),
                    normal: Vec3f::new(0.0, 1.0, 0.0),
                });
            }
        }
        None
    }

    fn has_ray_caster(&self) -> bool {
        true
    }

    fn track(&self) -> Option<&Track> {
        Some(&self.track)
    }
}

/// AC's native camera definitions for the loaded car (rustyAC's `CarShape` + `DrivingCamera`
/// sources: car.ini `[GRAPHICS] DRIVEREYES`, `BONNET_CAMERA_POS`, `BUMPER_CAMERA_POS`,
/// `ON_BOARD_PITCH_ANGLE`, `BONNET_CAMERA_PITCH`, `BUMPER_CAMERA_PITCH`; dash_cam.ini
/// `[DASH_CAM] POS`; car.ini `[BASIC] GRAPHICS_OFFSET` / `GRAPHICS_PITCH_ROTATION` for the
/// model frame), converted to Godot local space (x right, y up, -z forward).
fn build_camera_info(sim: &Sim, data: &Path) -> VarDictionary {
    let mut info = VarDictionary::new();
    let mut offset = [0.0f32; 3];
    let mut gpitch = 0.0f32;
    let mut eye_model = [0.0f32, 0.6, 0.0];
    let mut eye_pitch = 0.0f32;
    let mut bonnet = [0.0f32; 3];
    let mut bumper = [0.0f32; 3];
    let mut bonnet_pitch = 0.0f32;
    let mut bumper_pitch = 0.0f32;
    if let Ok(ini) = IniReader::load(&data.join("car.ini")) {
        offset = ini.get_float3("BASIC", "GRAPHICS_OFFSET").unwrap_or([0.0; 3]);
        gpitch = ini.get_float("BASIC", "GRAPHICS_PITCH_ROTATION").unwrap_or(0.0).to_radians();
        eye_model = ini.get_float3("GRAPHICS", "DRIVEREYES").unwrap_or([0.0, 0.6, 0.0]);
        eye_pitch = ini.get_float("GRAPHICS", "ON_BOARD_PITCH_ANGLE").unwrap_or(0.0).to_radians();
        bonnet = ini.get_float3("GRAPHICS", "BONNET_CAMERA_POS").unwrap_or([0.0; 3]);
        bumper = ini.get_float3("GRAPHICS", "BUMPER_CAMERA_POS").unwrap_or([0.0; 3]);
        bonnet_pitch = ini.get_float("GRAPHICS", "BONNET_CAMERA_PITCH").unwrap_or(0.0).to_radians();
        bumper_pitch = ini.get_float("GRAPHICS", "BUMPER_CAMERA_PITCH").unwrap_or(0.0).to_radians();
    }
    let mut dash = [0.0f32; 3];
    if let Ok(ini) = IniReader::load(&data.join("dash_cam.ini")) {
        dash = ini.get_float3("DASH_CAM", "POS").unwrap_or([0.0; 3]);
    }
    // model frame -> body axes: q' = Rx(pitch) * q + offset (AC axes) -> Godot local
    let model_point = |q: [f32; 3]| -> Vector3 {
        let (s, c) = gpitch.sin_cos();
        let y = q[1] * c - q[2] * s;
        let z = q[1] * s + q[2] * c;
        Vector3::new(-(q[0] + offset[0]), y + offset[1], -(z + offset[2]))
    };
    info.set("eye", model_point(eye_model));
    info.set("eye_pitch", eye_pitch as f64);
    info.set("dash", model_point(dash));
    info.set("bonnet", Vector3::new(-bonnet[0], bonnet[1], -bonnet[2]));
    info.set("bonnet_pitch", bonnet_pitch as f64);
    info.set("bumper", Vector3::new(-bumper[0], bumper[1], -bumper[2]));
    info.set("bumper_pitch", bumper_pitch as f64);
    info.set("onboard_fov", 54.0);
    info.set("model_offset", Vector3::new(-offset[0], offset[1], -offset[2]));
    info.set("model_pitch", (-gpitch) as f64);
    // rear axle midpoint (hub world matrices -> body local -> Godot local)
    let chassis = &sim.car.car;
    let h2 = chassis.suspensions[2].get_hub_world_matrix(&chassis.core).m[3];
    let h3 = chassis.suspensions[3].get_hub_world_matrix(&chassis.core).m[3];
    let mid = Vec3f::new((h2[0] + h3[0]) * 0.5, (h2[1] + h3[1]) * 0.5, (h2[2] + h3[2]) * 0.5);
    let local = chassis.core.world_to_local(chassis.body, &mid);
    info.set("rear_axle", Vector3::new(-local.x, local.y, -local.z));
    info
}

#[derive(GodotClass)]
#[class(init, base = Node3D)]
struct RustyACCar {
    base: Base<Node3D>,
    sim: Option<Sim>,
    /// The loaded AC track (physics meshes, surfaces, walls); `None`: flat oval ground.
    track: Option<Arc<Track>>,
    /// The AC track folder (for its visual kn5 models) and the car folder (for the car kn5).
    track_folder: Option<PathBuf>,
    car_folder: Option<PathBuf>,
    /// rustyAC's load report (meshes, triangles, timing split) and load time in ms.
    track_report: String,
    track_load_ms: i64,
    /// AC's native camera data of the loaded car (car.ini / dash_cam.ini), Godot local space.
    cam_info: VarDictionary,
}

#[godot_api]
impl RustyACCar {
    /// Loads an Assetto Corsa track folder (e.g. `.../content/tracks/spa`). `layout` is the
    /// track's config folder (`""` for the default layout). Must be called before `load_car`.
    /// Returns an empty string on success, the error message otherwise.
    #[func]
    fn load_track(&mut self, folder: GString, layout: GString) -> GString {
        let folder_s = folder.to_string();
        let layout_s = layout.to_string();
        let t0 = std::time::Instant::now();
        match rustyac_physics::track::load_track(Path::new(&folder_s), &layout_s) {
            Ok((track, report)) => {
                self.track_report = report.summary(&track);
                self.track_load_ms = t0.elapsed().as_millis() as i64;
                godot_print!("track load: {} ms | {}", self.track_load_ms, self.track_report.replace('\n', " | "));
                self.track = Some(Arc::new(track));
                self.track_folder = Some(Path::new(&folder_s).to_path_buf());
                GString::new()
            }
            Err(e) => GString::from(format!("rustyAC track: {e}").as_str()),
        }
    }

    /// What the loaded track gives: `loaded`, `name`, `length` (m), `spawn_position`
    /// (Godot space), `spawn_yaw` (Godot yaw, rad), `has_spawn`, `ai_line` (bool).
    #[func]
    fn get_track_info(&self) -> VarDictionary {
        let mut d = VarDictionary::new();
        let Some(track) = &self.track else {
            d.set("loaded", false);
            return d;
        };
        d.set("loaded", true);
        d.set("name", track.name.as_str());
        d.set("length", track.length() as f64);
        d.set("ai_line", track.ai_line().is_some());
        d.set("load_ms", self.track_load_ms);
        d.set("load_report", self.track_report.as_str());
        let pose = track
            .spawn_pose("START", 0)
            .or_else(|| track.spawn_pose("PIT", 0))
            .or_else(|| track.spawn_pose("HOTLAP_START", 0));
        if let Some((pos, tail)) = pose {
            d.set("spawn_position", ac_to_godot_pos(pos));
            // AC forward = -tail; Godot forward = F(forward_ac); yaw from forward (-sin, 0, -cos).
            let fwd_ac = Vec3f::new(-tail.x, -tail.y, -tail.z);
            let fwd_g = ac_to_godot_pos(fwd_ac);
            d.set("spawn_yaw", (-fwd_g.x).atan2(-fwd_g.z) as f64);
            d.set("has_spawn", true);
        } else {
            d.set("has_spawn", false);
        }
        d
    }

    /// Builds Godot meshes for the loaded track's physics meshes under `parent`, one
    /// `MeshInstance3D` per surface key (asphalt, kerbs, grass, walls, ...), coloured by
    /// surface. The geometry is the physics geometry itself (AC axes -> Godot axes), so
    /// the picture matches the road and walls the car actually hits. Returns the number of
    /// triangles, or -1 when no track is loaded.
    #[func]
    fn build_track_visual(&self, mut parent: Gd<Node>) -> i64 {
        // Rust Vec buffers (one bulk conversion per array): pushing into a PackedArray goes
        // through the engine for every element, which is slow on a phone.
        struct Group {
            verts: Vec<Vector3>,
            normals: Vec<Vector3>,
            indices: Vec<i32>,
            color: Color,
            tris: i64,
        }
        let t0 = std::time::Instant::now();
        let Some(track) = &self.track else { return -1 };
        let mut groups: BTreeMap<String, Group> = BTreeMap::new();
        for (i, geom) in track.world.meshes.iter().enumerate() {
            let key = track.surfaces.get(i).map(|s| s.key.clone()).unwrap_or_default();
            let color = surface_color(&key);
            let group = groups.entry(key).or_insert_with(|| Group {
                verts: Vec::new(),
                normals: Vec::new(),
                indices: Vec::new(),
                color,
                tris: 0,
            });
            let mesh = &geom.data.mesh;
            let vcount = mesh.vertices.len();
            if vcount == 0 || vcount > u16::MAX as usize {
                continue;
            }
            let base = group.verts.len() as i32;
            group.verts.extend(mesh.vertices.iter().map(|v| Vector3::new(-v[0], v[1], -v[2])));
            // Smooth vertex normals from the face normals; the Z flip mirrors normals too.
            let mut normals = vec![[0.0f32; 3]; vcount];
            let idx = &mesh.indices;
            let mut t = 0usize;
            while t + 2 < idx.len() {
                let (a, b, c) = (idx[t] as usize, idx[t + 1] as usize, idx[t + 2] as usize);
                t += 3;
                if a >= vcount || b >= vcount || c >= vcount {
                    continue;
                }
                let (va, vb, vc) = (mesh.vertices[a], mesh.vertices[b], mesh.vertices[c]);
                let ab = [vb[0] - va[0], vb[1] - va[1], vb[2] - va[2]];
                let ac = [vc[0] - va[0], vc[1] - va[1], vc[2] - va[2]];
                let n = [
                    ab[1] * ac[2] - ab[2] * ac[1],
                    ab[2] * ac[0] - ab[0] * ac[2],
                    ab[0] * ac[1] - ab[1] * ac[0],
                ];
                for &k in &[a, b, c] {
                    normals[k][0] += n[0];
                    normals[k][1] += n[1];
                    normals[k][2] += n[2];
                }
                // A proper rotation keeps the winding.
                group.indices.push(base + a as i32);
                group.indices.push(base + b as i32);
                group.indices.push(base + c as i32);
                group.tris += 1;
            }
            for n in &normals {
                let len = (n[0] * n[0] + n[1] * n[1] + n[2] * n[2]).sqrt();
                let (x, y, z) = if len > 1e-9 { (n[0] / len, n[1] / len, n[2] / len) } else { (0.0, 1.0, 0.0) };
                group.normals.push(Vector3::new(-x, y, -z));
            }
        }
        let cpu_ms = t0.elapsed().as_millis();
        let mut total_tris = 0i64;
        for (key, group) in groups {
            if group.indices.is_empty() {
                continue;
            }
            let mut arrays = VarArray::new();
            arrays.resize(13, &Variant::nil());
            arrays.set(0, &Variant::from(PackedVector3Array::from(group.verts)));
            arrays.set(1, &Variant::from(PackedVector3Array::from(group.normals)));
            arrays.set(12, &Variant::from(PackedInt32Array::from(group.indices)));
            let mut mesh = ArrayMesh::new_gd();
            mesh.add_surface_from_arrays(PrimitiveType::TRIANGLES, &arrays);
            let mut mat = StandardMaterial3D::new_gd();
            mat.set_albedo(group.color);
            // Coloured surface map for the phone (no track textures): unshaded, so the
            // physics meshes read clearly whatever way their normals point and without
            // shadow acne from double-sided geometry.
            mat.set_shading_mode(ShadingMode::UNSHADED);
            mat.set_cull_mode(CullMode::DISABLED);
            let mut mi = MeshInstance3D::new_alloc();
            mi.set_name(&StringName::from(format!("Surface_{key}").as_str()));
            mi.set_mesh(&mesh);
            mi.set_material_override(&mat);
            parent.add_child(&mi);
            total_tris += group.tris;
        }
        godot_print!("track visual (physics meshes): {} tris in {} ms (arrays {} ms)", total_tris, t0.elapsed().as_millis(), cpu_ms);
        total_tris
    }

    /// Imports the track's real visual models (the kn5 files listed in the track's
    /// `models.ini`) under `parent`, with their textures. Returns the number of triangles,
    /// or -1 when no track folder is known.
    #[func]
    fn build_track_kn5_visual(&mut self, mut parent: Gd<Node>) -> i64 {
        let t0 = std::time::Instant::now();
        let Some(folder) = self.track_folder.clone() else { return -1 };
        let text = std::fs::read_to_string(folder.join("models.ini")).unwrap_or_default();
        let mut files: Vec<String> = Vec::new();
        let mut in_model = false;
        for line in text.lines() {
            let line = line.trim();
            if line.starts_with('[') {
                in_model = line.to_ascii_uppercase().starts_with("[MODEL");
            } else if in_model {
                if let Some(rest) = line.strip_prefix("FILE=") {
                    let name = rest.trim().trim_matches('"').to_string();
                    if !name.is_empty() {
                        files.push(name);
                    }
                }
            }
        }
        if files.is_empty() {
            if let Ok(rd) = std::fs::read_dir(&folder) {
                for e in rd.flatten() {
                    let name = e.file_name().to_string_lossy().to_string();
                    if name.to_ascii_lowercase().ends_with(".kn5") {
                        files.push(name);
                    }
                }
                files.sort();
            }
        }
        let mut stats = kn5_import::ImportStats::default();
        let physics_meshes = self.track.as_ref().map_or(0, |t| t.world.meshes.len());
        for file in &files {
            let path = folder.join(file);
            // The track's physics/barriers mesh set (same meshes as `Track::world`, one
            // atlas material) is drawn by AC with its own surface shader; imported as a
            // plain textured mesh its atlas covers the real road, so it is skipped.
            if let Ok(probe) = rustyac_content::kn5::Kn5::open(&path) {
                let mesh_nodes = probe.nodes.iter().filter(|n| n.mesh.is_some()).count();
                if physics_meshes > 0 && mesh_nodes == physics_meshes && probe.materials.len() <= 1 {
                    godot_print!("track visual (kn5): skip {file} (physics/barriers meshes, {mesh_nodes} nodes)");
                    continue;
                }
            }
            let base = format!("Track_{}", file.trim_end_matches(".kn5"));
            if let Err(e) = kn5_import::import_kn5(&mut parent, &path, &base, CullMode::DISABLED, false, &mut stats) {
                godot_warn!("kn5 {file}: {e}");
            }
        }
        godot_print!(
            "track visual (kn5): {} files, {} tris, {} materials, {} textures in {} ms",
            files.len(),
            stats.tris,
            stats.materials,
            stats.textures,
            t0.elapsed().as_millis()
        );
        stats.tris
    }

    /// Imports the car's real visual model (the main `*.kn5` in the car folder, not
    /// `collider.kn5` and not a LOD) under `parent`, with its textures. Returns the number
    /// of triangles, or -1 when no car folder is known.
    #[func]
    fn build_car_kn5_visual(&mut self, mut parent: Gd<Node>) -> i64 {
        let t0 = std::time::Instant::now();
        let Some(folder) = self.car_folder.clone() else { return -1 };
        let mut candidates: Vec<PathBuf> = Vec::new();
        if let Ok(rd) = std::fs::read_dir(&folder) {
            for e in rd.flatten() {
                let name = e.file_name().to_string_lossy().to_string();
                let lower = name.to_ascii_lowercase();
                if lower.ends_with(".kn5") && lower != "collider.kn5" && !lower.contains("_lod_") {
                    candidates.push(e.path());
                }
            }
        }
        candidates.sort();
        let Some(path) = candidates.first() else { return -1 };
        let mut stats = kn5_import::ImportStats::default();
        if let Err(e) = kn5_import::import_kn5(&mut parent, path, "Car", CullMode::BACK, true, &mut stats) {
            godot_warn!("car kn5: {e}");
            return -1;
        }
        godot_print!(
            "car visual (kn5): {} tris, {} materials, {} textures in {} ms",
            stats.tris,
            stats.materials,
            stats.textures,
            t0.elapsed().as_millis()
        );
        stats.tris
    }

    /// Loads an Assetto Corsa car data folder. With a track loaded the car drives on the
    /// track (ground, walls, spawn); otherwise on the flat oval ground (`radius_x`,
    /// `radius_z`, `half_width`: the asphalt ring in m, same ellipse as
    /// `scripts/track_builder.gd`). Returns an empty string on success.
    #[func]
    fn load_car(&mut self, data_path: GString, radius_x: f32, radius_z: f32, half_width: f32) -> GString {
        let t0 = std::time::Instant::now();
        let path = data_path.to_string();
        self.car_folder = Path::new(&path).parent().map(|p| p.to_path_buf());
        let env = ChassisEnvironment::default();
        let device = ScriptedDevice::default();
        let oval = OvalGround { radius_x, radius_z, half_width };
        let track = self.track.clone();
        let (car, ground) = match track.clone() {
            Some(track) => {
                let ground_box: Box<dyn RayTrackCollisionProvider + Send> = Box::new(SafeTrackGround::new(Arc::clone(&track)));
                match VanillaCar::new(Path::new(&path), env, ground_box, RAND_SEED, 0.0, device) {
                    Ok(car) => (car, None),
                    Err(e) => return GString::from(format!("rustyAC: {e}").as_str()),
                }
            }
            None => match VanillaCar::new(Path::new(&path), env, Box::new(oval), RAND_SEED, 0.0, device) {
                Ok(car) => (car, Some(oval)),
                Err(e) => return GString::from(format!("rustyAC: {e}").as_str()),
            },
        };
        let mut sim = Sim::new(car, ground);
        if let Some(track) = track {
            // Timing lines, lap invalidation and the collision pass against the track's meshes.
            sim.car.car.set_track(track);
            if let Some(root) = ac_root_of(&path) {
                // The car's own `collider.kn5` for wall contacts; the floor boxes work without it.
                let _ = sim.car.car.load_collider_mesh(&root);
            } else if let Some(car_dir) = Path::new(&path).parent() {
                // Bundled car folder (user://car_data/<model>/): collider.kn5 sits next to
                // the data folder. The box colliders only hit track surfaces, so without
                // this mesh the car drives straight through walls.
                let kn5 = car_dir.join("collider.kn5");
                if kn5.is_file() {
                    if let Ok((vertices, indices)) = rustyac_physics::car::colliders::load_collider_kn5(&kn5) {
                        let mut matrix = Mat44f::IDENTITY;
                        if let Ok(ini) = IniReader::load(&Path::new(&path).join("car.ini")) {
                            let off = ini.get_float3("BASIC", "GRAPHICS_OFFSET").unwrap_or([0.0; 3]);
                            let pitch = ini.get_float("BASIC", "GRAPHICS_PITCH_ROTATION").unwrap_or(0.0);
                            matrix = rustyac_physics::car::colliders::make_body_matrix(
                                &Vec3f::new(off[0], off[1], off[2]),
                                pitch * 0.017453,
                            );
                        }
                        sim.car.car.init_collider_mesh(rustyac_physics::car::colliders::ColliderMesh { vertices, indices, matrix });
                    }
                }
            }
        }
        sim.place(Vector3::ZERO, 0.0);
        sim.run_spawn();
        self.cam_info = build_camera_info(&sim, Path::new(&path));
        godot_print!("car load: {} ms ({})", t0.elapsed().as_millis(), path);
        self.sim = Some(sim);
        GString::new()
    }

    /// AC's native camera definitions of the loaded car, in Godot local space (car Node3D):
    /// `eye`/`eye_pitch`, `bonnet`/`bonnet_pitch`, `bumper`/`bumper_pitch`, `dash`,
    /// `rear_axle`, `onboard_fov`, and the model placement `model_offset`/`model_pitch`
    /// (car.ini `GRAPHICS_OFFSET` / `GRAPHICS_PITCH_ROTATION`). Empty without a car.
    #[func]
    fn get_camera_info(&self) -> VarDictionary {
        self.cam_info.clone()
    }

    /// Simplifies a mesh with meshoptimizer (`meshopt::simplify`): returns `verts`, `normals`,
    /// `uvs`, `indices` (compacted) and `tris`. Used by `tools/export_spa_visual.gd` to build
    /// the phone's compact track visual pack. `ratio` 1.0 returns the mesh unchanged.
    #[cfg(not(target_os = "android"))]
    #[func]
    fn simplify_mesh(
        &self,
        verts: PackedVector3Array,
        normals: PackedVector3Array,
        uvs: PackedVector2Array,
        indices: PackedInt32Array,
        ratio: f32,
    ) -> VarDictionary {
        let mut out = VarDictionary::new();
        let vs = verts.as_slice();
        let ns = normals.as_slice();
        let us = uvs.as_slice();
        let idx = indices.as_slice();
        let n = vs.len();
        let unchanged = |out: &mut VarDictionary| {
            out.set("verts", &Variant::from(verts.clone()));
            out.set("normals", &Variant::from(normals.clone()));
            out.set("uvs", &Variant::from(uvs.clone()));
            out.set("indices", &Variant::from(indices.clone()));
            out.set("tris", (idx.len() / 3) as i64);
        };
        if n == 0 || idx.len() < 3 || ratio >= 0.999 || idx.len() / 3 < 64 {
            unchanged(&mut out);
            return out;
        }
        // Interleaved 8 x f32 per vertex: position, normal, uv (meshopt reads the position at
        // offset 0, stride 32).
        let mut buf: Vec<f32> = Vec::with_capacity(n * 8);
        for i in 0..n {
            let p = vs[i];
            let nn = ns.get(i).copied().unwrap_or(Vector3::new(0.0, 1.0, 0.0));
            let uv = us.get(i).copied().unwrap_or(Vector2::ZERO);
            buf.extend_from_slice(&[p.x, p.y, p.z, nn.x, nn.y, nn.z, uv.x, uv.y]);
        }
        let bytes: &[u8] = unsafe { std::slice::from_raw_parts(buf.as_ptr() as *const u8, buf.len() * 4) };
        let adapter = match meshopt::VertexDataAdapter::new(bytes, 32, 0) {
            Ok(a) => a,
            Err(_) => {
                unchanged(&mut out);
                return out;
            }
        };
        let ids: Vec<u32> = idx.iter().map(|&i| i.max(0) as u32).collect();
        let target: usize = (((ids.len() as f32 * ratio) as usize) / 3 * 3).max(3);
        let new_idx = meshopt::simplify(&ids, &adapter, target, 0.2, meshopt::SimplifyOptions::Permissive, None);
        if new_idx.len() < 3 {
            unchanged(&mut out);
            return out;
        }
        let mut remap: Vec<i32> = vec![-1; n];
        let mut ov: Vec<Vector3> = Vec::new();
        let mut on: Vec<Vector3> = Vec::new();
        let mut ou: Vec<Vector2> = Vec::new();
        let mut oi: Vec<i32> = Vec::with_capacity(new_idx.len());
        for &raw in &new_idx {
            let old = raw as usize;
            if old >= n {
                continue;
            }
            let ni = if remap[old] < 0 {
                let ni = ov.len() as i32;
                remap[old] = ni;
                ov.push(vs[old]);
                on.push(ns.get(old).copied().unwrap_or(Vector3::new(0.0, 1.0, 0.0)));
                ou.push(us.get(old).copied().unwrap_or(Vector2::ZERO));
                ni
            } else {
                remap[old]
            };
            oi.push(ni);
        }
        out.set("verts", &Variant::from(PackedVector3Array::from(ov)));
        out.set("normals", &Variant::from(PackedVector3Array::from(on)));
        out.set("uvs", &Variant::from(PackedVector2Array::from(ou)));
        let tris = (oi.len() / 3) as i64;
        out.set("indices", &Variant::from(PackedInt32Array::from(oi)));
        out.set("tris", tris);
        out
    }

    /// Android stub: the exporter runs on the desktop only; returns the mesh unchanged.
    #[cfg(target_os = "android")]
    #[func]
    fn simplify_mesh(
        &self,
        verts: PackedVector3Array,
        normals: PackedVector3Array,
        uvs: PackedVector2Array,
        indices: PackedInt32Array,
        _ratio: f32,
    ) -> VarDictionary {
        let mut out = VarDictionary::new();
        out.set("tris", (indices.len() / 3) as i64);
        out.set("verts", &Variant::from(verts));
        out.set("normals", &Variant::from(normals));
        out.set("uvs", &Variant::from(uvs));
        out.set("indices", &Variant::from(indices));
        out
    }

    /// Adds one mesh of the compact track visual pack (`LPM1` file written by
    /// `tools/export_spa_visual.gd`) under `parent`: raw vertices/normals/uvs/indices and a
    /// PNG texture (kept as `.tex` so Godot does not import it). Returns the triangle count.
    #[func]
    fn add_pack_mesh(
        &self,
        mut parent: Gd<Node>,
        mesh_path: GString,
        tex_path: GString,
        color: Color,
        alpha: f32,
        unshaded: bool,
        transparency: i64,
        alpha_scissor_threshold: f32,
    ) -> i64 {
        let Ok(bytes) = std::fs::read(mesh_path.to_string()) else { return -1 };
        if bytes.len() < 12 || &bytes[0..4] != b"LPM1" {
            return -1;
        }
        let rd_u32 = |at: usize| u32::from_le_bytes([bytes[at], bytes[at + 1], bytes[at + 2], bytes[at + 3]]);
        let nv = rd_u32(4) as usize;
        let ni = rd_u32(8) as usize;
        let need = 12 + nv * 32 + ni * 4;
        if bytes.len() < need || ni < 3 {
            return -1;
        }
        let mut at = 12usize;
        let mut read_f32s = |count: usize| -> Vec<f32> {
            let mut v = Vec::with_capacity(count);
            for _ in 0..count {
                v.push(f32::from_le_bytes([bytes[at], bytes[at + 1], bytes[at + 2], bytes[at + 3]]));
                at += 4;
            }
            v
        };
        let pos = read_f32s(nv * 3);
        let nor = read_f32s(nv * 3);
        let uvr = read_f32s(nv * 2);
        let mut ov: Vec<Vector3> = Vec::with_capacity(nv);
        let mut on: Vec<Vector3> = Vec::with_capacity(nv);
        let mut ou: Vec<Vector2> = Vec::with_capacity(nv);
        for i in 0..nv {
            ov.push(Vector3::new(pos[i * 3], pos[i * 3 + 1], pos[i * 3 + 2]));
            on.push(Vector3::new(nor[i * 3], nor[i * 3 + 1], nor[i * 3 + 2]));
            ou.push(Vector2::new(uvr[i * 2], uvr[i * 2 + 1]));
        }
        let mut oi: Vec<i32> = Vec::with_capacity(ni);
        for _ in 0..ni {
            let index = rd_u32(at);
            if index as usize >= nv { return -1; }
            oi.push(index as i32);
            at += 4;
        }
        let mut arrays = VarArray::new();
        arrays.resize(13, &Variant::nil());
        arrays.set(0, &Variant::from(PackedVector3Array::from(ov)));
        arrays.set(1, &Variant::from(PackedVector3Array::from(on)));
        arrays.set(4, &Variant::from(PackedVector2Array::from(ou)));
        arrays.set(12, &Variant::from(PackedInt32Array::from(oi)));
        let mut mesh = ArrayMesh::new_gd();
        mesh.add_surface_from_arrays(PrimitiveType::TRIANGLES, &arrays);
        let mut mat = StandardMaterial3D::new_gd();
        mat.set_cull_mode(CullMode::DISABLED);
        // Sharper road/kerb textures at grazing angles (big win for the track look).
        mat.set_texture_filter(TextureFilter::LINEAR_WITH_MIPMAPS_ANISOTROPIC);
        if unshaded {
            mat.set_shading_mode(ShadingMode::UNSHADED);
            mat.set_albedo(Color::from_rgba(color.r, color.g, color.b, alpha));
        } else {
            mat.set_roughness(0.9);
            mat.set_specular(0.15);
            mat.set_metallic(0.0);
            mat.set_albedo(Color::from_rgba(color.r, color.g, color.b, alpha));
        }
        let tex_s = tex_path.to_string();
        let mut texture_has_alpha = false;
        if !tex_s.is_empty() {
            if let Ok(tb) = std::fs::read(&tex_s) {
                let mut img = Image::new_gd();
                if img.load_png_from_buffer(&PackedByteArray::from(&tb[..])) == godot::global::Error::OK {
                    let _ = img.generate_mipmaps();
                    if let Some(tex) = ImageTexture::create_from_image(&img) {
                        mat.set_texture(TextureParam::ALBEDO, &tex);
                    }
                    texture_has_alpha = img.detect_alpha().ord() != 0;
                }
            }
        }
        // Explicit source material semantics win over texture contents. Older packs
        // lacked the mode: preserve translucent colors, otherwise treat alpha cards
        // as cutouts so foliage participates in depth and shadow passes.
        let mode = match transparency {
            0 => Transparency::DISABLED,
            1 => Transparency::ALPHA,
            2 => Transparency::ALPHA_SCISSOR,
            _ if alpha < 0.999 => Transparency::ALPHA,
            _ if texture_has_alpha => Transparency::ALPHA_SCISSOR,
            _ => Transparency::DISABLED,
        };
        mat.set_transparency(mode);
        mat.set_alpha_scissor_threshold(alpha_scissor_threshold.clamp(0.0, 1.0));
        let mut mi = MeshInstance3D::new_alloc();
        let stem = std::path::Path::new(&mesh_path.to_string())
            .file_stem()
            .map(|s| s.to_string_lossy().to_string())
            .unwrap_or_default();
        mi.set_name(&StringName::from(format!("Pack_{stem}").as_str()));
        mi.set_mesh(&mesh);
        mi.set_material_override(&mat);
        parent.add_child(&mi);
        (ni / 3) as i64
    }

    /// Teleports the car to a Godot position with a Godot yaw (rad) and re-runs the
    /// game's spawn sequence (drop onto the wheels, select first gear).
    #[func]
    fn reset_car(&mut self, godot_pos: Vector3, yaw: f32) {
        let Some(sim) = self.sim.as_mut() else { return };
        sim.place(godot_pos, yaw);
        sim.run_spawn();
    }

    /// Player input. `steer` -1..1 (positive = right), `gas` / `brake` 0..1.
    /// Steering ramps toward the target (touch buttons / keyboard).
    #[func]
    fn set_controls(&mut self, steer: f32, gas: f32, brake: f32) {
        let Some(sim) = self.sim.as_mut() else { return };
        sim.analog_mode = false;
        sim.touch_mode = false;
        sim.steer_target = steer.clamp(-1.0, 1.0);
        sim.gas = gas.clamp(0.0, 1.0);
        sim.brake = brake.clamp(0.0, 1.0);
    }

    /// Player input from an analog stick / wheel: `steer` is the steering position and is
    /// applied as given, without the touch/keyboard ramp.
    #[func]
    fn set_controls_analog(&mut self, steer: f32, gas: f32, brake: f32) {
        let Some(sim) = self.sim.as_mut() else { return };
        let s = steer.clamp(-1.0, 1.0);
        sim.analog_mode = true;
        sim.touch_mode = false;
        sim.steer_target = s;
        sim.steer_raw = s;
        sim.steer = s;
        sim.gas = gas.clamp(0.0, 1.0);
        sim.brake = brake.clamp(0.0, 1.0);
    }

    /// Touch layer (the iOS port's steering wheel + pedals): direct steering, no ramp, no
    /// gamepad assist; the touch curves are applied by the caller.
    #[func]
    fn set_controls_direct(&mut self, steer: f32, gas: f32, brake: f32) {
        let Some(sim) = self.sim.as_mut() else { return };
        let s = steer.clamp(-1.0, 1.0);
        sim.analog_mode = true;
        sim.touch_mode = true;
        sim.steer_target = s;
        sim.steer_raw = s;
        sim.steer = s;
        sim.gas = gas.clamp(0.0, 1.0);
        sim.brake = brake.clamp(0.0, 1.0);
    }

    #[func]
    fn set_handbrake(&mut self, value: f32) {
        if let Some(sim) = self.sim.as_mut() {
            sim.handbrake = value.clamp(0.0, 1.0);
        }
    }

    /// Gear paddles: held while the button is down (ignored with the automatic gearbox on).
    #[func]
    fn set_shift(&mut self, up: bool, down: bool) {
        if let Some(sim) = self.sim.as_mut() {
            sim.shift_up = up;
            sim.shift_down = down;
        }
    }

    /// AC's "automatic gearbox" aid: true = the auto shifter changes gears (default),
    /// false = manual, driven by `set_shift`.
    #[func]
    fn set_auto_gearbox(&mut self, enabled: bool) {
        if let Some(sim) = self.sim.as_mut() {
            sim.car.car.auto_shifter.is_active = enabled;
        }
    }

    /// Speed-sensitivity `k` of the gamepad assist's steering lock: full stick at speed v
    /// gives 1 / (1 + v * k) of full lock (0.031 = AC's 31 % sensitivity).
    #[func]
    fn set_steer_sensitivity(&mut self, k: f32) {
        if let Some(sim) = self.sim.as_mut() {
            sim.steer_sens_k = k.clamp(0.0, 0.2);
        }
    }

    /// AC's driving aids (`assists.ini [ASSISTS]`): `abs` / `tc` 0 = off, 1 = factory (as
    /// the car's electronics.ini says), 2 = on; `stability_percent` 0..100. Used by the
    /// difficulty presets (娱乐玩家 / 中级车手 / 职业难度).
    #[func]
    fn set_driving_assists(&mut self, abs: i32, tc: i32, stability_percent: f32) {
        if let Some(sim) = self.sim.as_mut() {
            if let Some(aids) = sim.car.car.aids.as_mut() {
                aids.base_mut().apply_driving_assists(abs, tc, stability_percent);
            }
        }
    }

    /// Gamepad steering assist (speed-sensitive lock, understeer limit, auto countersteer).
    #[func]
    fn set_steer_assist(&mut self, enabled: bool) {
        if let Some(sim) = self.sim.as_mut() {
            sim.assist = enabled;
        }
    }

    /// Call once per Godot physics tick. Returns the number of AC steps (3 ms) run.
    #[func]
    fn advance(&mut self, delta: f64) -> i64 {
        match self.sim.as_mut() {
            Some(sim) => sim.advance(delta) as i64,
            None => 0,
        }
    }

    /// Interpolated pose for rendering, between the last two AC steps.
    #[func]
    fn sample_transform(&self) -> Transform3D {
        match &self.sim {
            Some(sim) => sim.sample(),
            None => Transform3D::IDENTITY,
        }
    }

    /// Telemetry for the HUD and tests: speed_kmh, rpm, gear (AC shared-memory
    /// numbering: 0 R, 1 N, 2 first...), steps, position, velocity, steer, on_track.
    #[func]
    fn get_state(&self) -> VarDictionary {
        let mut d = VarDictionary::new();
        let Some(sim) = &self.sim else { return d };
        let chassis = &sim.car.car;
        let page = chassis.physics_page.as_ref();
        let word = |name: &str| page.and_then(|p| p.get(name)).unwrap_or(0);
        d.set("speed_kmh", (chassis.speed * 3.6) as f64);
        // The shared-memory page stores rpms and gear as integers (PAGE_FIELDS kinds 'i').
        d.set("rpm", word("rpms") as i32 as i64);
        d.set("gear", word("gear") as i64);
        d.set("steps", sim.steps as i64);
        d.set("position", sim.curr_pos);
        d.set("velocity", ac_to_godot_pos(chassis.core.get_velocity(chassis.body)));
        d.set("steer", sim.steer as f64);
        d.set("steer_angle_rad", (chassis.controls.steer * chassis.steer_lock).to_radians() as f64);
        d.set("steer_raw", sim.steer_raw as f64);
        d.set("assist", sim.assist && sim.analog_mode);
        d.set("gas", sim.gas as f64);
        d.set("brake", sim.brake as f64);
        // Largest tyre slip over peak grip (1.0 = at the grip peak): for vibration / HUD.
        let slip = chassis.tyres.iter().map(|t| t.status.nd_slip.abs()).fold(0.0f32, f32::max);
        d.set("slip", slip as f64);
        d.set("handbrake", sim.handbrake as f64);
        // Pedal app inputs: clutch pedal position (1 = pedal up), and a force-feedback proxy:
        // the front tyres' lateral force (what a wheel's FFB would carry), 1.0 = 6000 N.
        d.set("clutch", f32::from_bits(word("clutch")) as f64);
        let ff = (chassis.tyres[0].status.fy.abs() + chassis.tyres[1].status.fy.abs()) / 6000.0;
        d.set("ff", ff.min(1.0) as f64);
        d.set("ff_raw", ff as f64);
        // Engine redline (limiter rpm) and the driver aids' activity from the physics page.
        let max_rpm = chassis.drivetrain.as_ref().map_or(8000, |d| d.engine().get_limiter_rpm());
        d.set("max_rpm", max_rpm as i64);
        d.set("abs", f32::from_bits(word("abs")) as f64);
        d.set("tc", f32::from_bits(word("tc")) as f64);
        // Lap timing (track timing lines) and fuel.
        let tp = &chassis.transponder;
        d.set("lap_time_ms", tp.t as i64);
        d.set("last_lap_ms", tp.last_lap as i64);
        d.set("best_lap_ms", tp.best_lap as i64);
        d.set("lap_count", tp.lap_count as i64);
        d.set("last_lap_valid", tp.was_last_lap_valid);
        d.set("fuel", chassis.fuel);
        d.set("fuel_capacity", chassis.requested_fuel as f64);
        d.set("has_telemetry", page.is_some());
        let on_track = match sim.ground {
            Some(oval) => {
                let ac = godot_to_ac_pos(sim.curr_pos);
                oval.on_track(ac.x, ac.z)
            }
            // A real track: on the track when all four tyres stand on valid track surfaces
            // (asphalt / kerbs; grass, gravel and the void count as off track).
            None => chassis
                .tyres
                .iter()
                .all(|t| t.surface_def.as_ref().is_some_and(|s| s.is_valid_track)),
        };
        d.set("on_track", on_track);
        d
    }

    #[func]
    fn is_loaded(&self) -> bool {
        self.sim.is_some()
    }

    #[func]
    fn get_step_count(&self) -> i64 {
        self.sim.as_ref().map_or(0, |s| s.steps as i64)
    }
}

#[gdextension(entry_symbol = rustyac_bridge_init)]
unsafe impl ExtensionLibrary for RustyACCar {}
