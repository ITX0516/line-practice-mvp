// SPDX-License-Identifier: GPL-3.0-or-later
//! `RustyACCar`: a Godot `Node3D` whose motion is computed by rustyAC's Vanilla
//! (Assetto Corsa 1:1) car physics.
//!
//! Godot keeps its default 60 Hz `_physics_process`; the GDScript owner calls
//! [`RustyACCar::advance`] every physics tick and the node runs AC's 3 ms steps
//! (333.33 Hz) from an accumulator. Rendering interpolates between the last two
//! physics steps with [`RustyACCar::sample_transform`].
//!
//! rustyAC needs an Assetto Corsa car data folder (`car.ini`, `tyres.ini`,
//! `drivetrain.ini`, ...). It is loaded from the user's own AC install and is
//! never bundled with this project.

use std::path::Path;

use godot::builtin::{Basis, GString, Quaternion, Transform3D, VarDictionary, Vector3};
use godot::classes::Node3D;
use godot::prelude::*;

use rustyac_physics::car::vanilla_car::{ScriptedDevice, VanillaCar};
use rustyac_physics::car::ChassisEnvironment;
use rustyac_physics::tyre::{RayCastResult, RayTrackCollisionProvider, SurfaceDef};
use rustyac_physics::vecmath::{Mat44f, Vec3f};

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

/// AC world (left-handed, +X right, +Y up, +Z forward) -> Godot world
/// (right-handed, -Z forward): flip Z.
fn ac_to_godot_pos(p: Vec3f) -> Vector3 {
    Vector3::new(p.x, p.y, -p.z)
}

/// AC body matrix (row 0..2 = the body's x/y/z axes in world space) -> Godot basis.
/// World: flip Z. Local: AC's forward is +Z, Godot's forward is -Z, so the local Z
/// axis is flipped too (the basis's third column is the image of Godot local +Z).
fn ac_to_godot_basis(m: &Mat44f) -> Basis {
    let axis = |i: usize| Vector3::new(m.m[i][0], m.m[i][1], -m.m[i][2]);
    Basis::from_cols(axis(0), axis(1), -axis(2))
}

fn godot_to_ac_pos(p: Vector3) -> Vec3f {
    Vec3f::new(p.x, p.y, -p.z)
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
    /// Copy of the car's ground, to tell the HUD whether the car is on the asphalt.
    ground: OvalGround,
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
}

impl Sim {
    fn new(mut car: VanillaCar<ScriptedDevice>, ground: OvalGround) -> Sim {
        // Mobile has no clutch pedal or shifter: the game's own aids do it.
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
        }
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

    /// Puts the car on the flat ground at a Godot position, facing the Godot yaw (rad).
    fn place(&mut self, godot_pos: Vector3, yaw: f32) {
        let (sin, cos) = yaw.sin_cos();
        // Godot forward (-Z) turned by yaw about +Y.
        let forward_g = Vector3::new(-sin, 0.0, -cos);
        // Back to AC axes (flip Z); `force_rotation` wants the direction of the tail.
        let forward_ac = Vec3f::new(forward_g.x, 0.0, -forward_g.z);
        let tail = Vec3f::new(-forward_ac.x, 0.0, -forward_ac.z);
        self.car.car.force_rotation(&tail);
        self.car.car.force_position(&godot_to_ac_pos(godot_pos));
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
    fn step_with(&mut self, gas: f32, brake: f32, steer: f32, handbrake: f32, gear_up: bool, clutch: f32) {
        {
            let c = &mut self.car.device.controls;
            c.gas = gas.clamp(0.0, 1.0);
            c.brake = brake.clamp(0.0, 1.0);
            // AC's device `steer` is +1 to the left of the car in Godot's frame (checked on
            // the flat ground: +1 turns the car toward +X when it faces +Z); the bridge's
            // API is +1 = right, like the touch buttons.
            c.steer = -steer.clamp(-1.0, 1.0);
            c.hand_brake = handbrake.clamp(0.0, 1.0);
            c.gear_up = gear_up;
            c.gear_dn = false;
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
            self.step_with(0.0, 0.0, 0.0, 0.0, gear_up, 1.0);
        }
        self.accumulator = 0.0;
        self.sync_pose_now();
    }

    /// Accumulates `delta` seconds and runs as many 3 ms steps as fit.
    fn advance(&mut self, delta: f64) -> u32 {
        self.accumulator += delta.clamp(0.0, MAX_FRAME_DELTA);
        let mut ran = 0u32;
        while self.accumulator >= DT as f64 && ran < MAX_STEPS_PER_FRAME {
            // Steering: ramps toward the target like AC's keyboard device; centers faster.
            let rate = if self.steer_target.abs() < self.steer.abs() { STEER_RETURN_SPEED } else { STEER_SPEED };
            let step = rate * DT;
            self.steer = if self.steer < self.steer_target {
                (self.steer + step).min(self.steer_target)
            } else {
                (self.steer - step).max(self.steer_target)
            };
            let (gas, brake, steer, handbrake) = (self.gas, self.brake, self.steer, self.handbrake);
            self.step_with(gas, brake, steer, handbrake, false, 1.0);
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

#[derive(GodotClass)]
#[class(init, base = Node3D)]
struct RustyACCar {
    base: Base<Node3D>,
    sim: Option<Sim>,
}

#[godot_api]
impl RustyACCar {
    /// Loads an Assetto Corsa car data folder and puts the car at the origin facing -Z.
    /// `radius_x`, `radius_z`, `half_width`: the asphalt ring of the flat ground (m), same
    /// ellipse as `scripts/track_builder.gd`; off the ring the surface is grass.
    /// Returns an empty string on success, the error message otherwise.
    #[func]
    fn load_car(&mut self, data_path: GString, radius_x: f32, radius_z: f32, half_width: f32) -> GString {
        let path = data_path.to_string();
        let env = ChassisEnvironment::default();
        let device = ScriptedDevice::default();
        let ground = OvalGround { radius_x, radius_z, half_width };
        let car = match VanillaCar::new(Path::new(&path), env, Box::new(ground), RAND_SEED, 0.0, device) {
            Ok(car) => car,
            Err(e) => return GString::from(format!("rustyAC: {e}").as_str()),
        };
        let mut sim = Sim::new(car, ground);
        sim.place(Vector3::ZERO, 0.0);
        sim.run_spawn();
        self.sim = Some(sim);
        GString::new()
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
    #[func]
    fn set_controls(&mut self, steer: f32, gas: f32, brake: f32) {
        let Some(sim) = self.sim.as_mut() else { return };
        sim.steer_target = steer.clamp(-1.0, 1.0);
        sim.gas = gas.clamp(0.0, 1.0);
        sim.brake = brake.clamp(0.0, 1.0);
    }

    #[func]
    fn set_handbrake(&mut self, value: f32) {
        if let Some(sim) = self.sim.as_mut() {
            sim.handbrake = value.clamp(0.0, 1.0);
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
    /// numbering: 0 R, 1 N, 2 first...), steps, position, velocity, steer.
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
        d.set("has_telemetry", page.is_some());
        let ac = godot_to_ac_pos(sim.curr_pos);
        d.set("on_track", sim.ground.on_track(ac.x, ac.z));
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
