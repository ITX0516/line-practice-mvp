// SPDX-License-Identifier: GPL-3.0-or-later
//! Assetto Corsa `kn5` models -> Godot nodes: the real visual track and car.
//!
//! A kn5 holds nodes (each with a transform), meshes (vertices, normals, UVs, u16 indices,
//! a material id) and embedded textures (DDS: DXT1/DXT3/DXT5 or uncompressed BGRA, a few
//! PNG). [`import_kn5`] turns one file into `MeshInstance3D`s under `parent`, one per
//! material, with the material's diffuse texture (uploaded as a compressed Godot image where
//! the GPU supports it), alpha-scissor / alpha-blend flags from the kn5 material, and the
//! node world matrices baked into the vertices (AC axes -> Godot axes: Z flipped, winding
//! swapped, normals mirrored).

use std::collections::{HashMap, HashSet};

use godot::builtin::{
    PackedByteArray, PackedInt32Array, PackedVector2Array, PackedVector3Array, StringName, VarArray,
    Variant, Vector2, Vector3,
};
use godot::classes::base_material_3d::{TextureFilter, CullMode, TextureParam, Transparency};
use godot::classes::image::Format as ImageFormat;
use godot::classes::mesh::PrimitiveType;
use godot::classes::{ArrayMesh, Image, ImageTexture, MeshInstance3D, Node, Node3D, StandardMaterial3D};
use godot::obj::NewGd;
use godot::prelude::*;
use rustyac_content::kn5::{Kn5, Kn5Reader, Material, Matrix};

/// Running totals of one or more imported kn5 files.
#[derive(Default, Clone)]
pub struct ImportStats {
    pub tris: i64,
    pub meshes: usize,
    pub materials: usize,
    pub textures: usize,
    /// Names of kn5 nodes that were imported as animatable (steering wheel, shifter, etc.),
    /// in file order. The GDScript side uses these to find and animate the parts.
    pub animatable_nodes: Vec<String>,
}

/// Classifies a kn5 node name into an animatable part, or `None` if it is a static part.
///
/// The kn5 node names are matched case-insensitively against known AC patterns. The steering
/// wheel is the primary target (it rotates with the driver's input); the shifter moves
/// between gears.
///
/// Corner-wheel nodes (`wheel_lf`, `wheel_rf`, `wheel_lr`, `wheel_rr`) are explicitly excluded
/// from the steering-wheel match — they are already animated via the suspension system.
pub fn classify_animatable(name: &str) -> Option<&'static str> {
    let lower = name.to_ascii_lowercase();
    // Corner wheels: these are NOT the steering wheel.
    if lower.contains("wheel_lf") || lower.contains("wheel_rf")
        || lower.contains("wheel_lr") || lower.contains("wheel_rr") {
        return None;
    }
    // Steering wheel: any node whose name contains "steer" (STEER_HR, STEER_LR, GEO_STEER, etc.).
    if lower.contains("steer") {
        return Some("steering");
    }
    // Shifter / gear lever: "shift", "shifter", or "gear_" prefix (but not "gearbox"/"gearing").
    if lower.contains("shift") || lower.contains("shifter") {
        return Some("shifter");
    }
    if (lower.starts_with("gear_") || lower == "gear") && !lower.contains("box") && !lower.contains("ing") {
        return Some("shifter");
    }
    None
}

/// Transforms an AC-space point by a kn5 matrix (row-vector convention: `w = p * M`).
fn apply_point(m: &Matrix, p: [f32; 3]) -> [f32; 3] {
    [
        p[0] * m[0][0] + p[1] * m[1][0] + p[2] * m[2][0] + m[3][0],
        p[0] * m[0][1] + p[1] * m[1][1] + p[2] * m[2][1] + m[3][1],
        p[0] * m[0][2] + p[1] * m[1][2] + p[2] * m[2][2] + m[3][2],
    ]
}

fn apply_dir(m: &Matrix, p: [f32; 3]) -> [f32; 3] {
    [
        p[0] * m[0][0] + p[1] * m[1][0] + p[2] * m[2][0],
        p[0] * m[0][1] + p[1] * m[1][1] + p[2] * m[2][1],
        p[0] * m[0][2] + p[1] * m[1][2] + p[2] * m[2][2],
    ]
}

/// Converts a kn5 row-vector 4x4 matrix into a Godot `Transform3D`.
///
/// kn5 matrices use the row-vector convention (`w = p * M`): row 3 holds the translation,
/// rows 0..3 hold the basis vectors (X, Y, Z). Godot's `Basis` is stored as columns
/// (col_a = X axis, col_b = Y axis, col_c = Z axis in parent space), so each kn5 row becomes
/// a Godot column. The translation is row 3 of the kn5 matrix.
fn matrix_to_transform3d(m: &Matrix) -> Transform3D {
    let origin = Vector3::new(m[3][0], m[3][1], m[3][2]);
    let x = Vector3::new(m[0][0], m[0][1], m[0][2]);
    let y = Vector3::new(m[1][0], m[1][1], m[1][2]);
    let z = Vector3::new(m[2][0], m[2][1], m[2][2]);
    Transform3D::new(Basis::from_rows(x, y, z), origin)
}

/// Converts an AC-space `Transform3D` (X left, Z forward, Y up) to Godot space
/// (X right, -Z forward, Y up) by negating the X and Z axes.
///
/// This is a proper rotation (180° around Y), so the winding order and UVs stay as authored
/// (no mirror, no U flip) — the same convention the static-vertex path uses.
fn ac_axes_to_godot_transform(t: Transform3D) -> Transform3D {
    // Godot's Basis stores columns: col_a = X axis, col_b = Y axis, col_c = Z axis.
    // Negating X and Z axes = negate col_a and col_c.
    let old_x = t.basis.col_a();
    let old_z = t.basis.col_c();
    let mut basis = t.basis;
    basis.set_col_a(Vector3::new(-old_x.x, old_x.y, old_x.z));
    basis.set_col_c(Vector3::new(-old_z.x, old_z.y, old_z.z));
    // The origin also needs X and Z negated.
    let origin = t.origin;
    Transform3D::new(basis, Vector3::new(-origin.x, origin.y, -origin.z))
}

/// DDS / PNG / JPEG bytes -> Godot texture. DXT formats are passed to the GPU compressed.
fn make_texture(bytes: &[u8]) -> Option<Gd<ImageTexture>> {
    if bytes.len() >= 128 && &bytes[0..4] == b"DDS " {
        let height = u32::from_le_bytes(bytes[12..16].try_into().ok()?) as i32;
        let width = u32::from_le_bytes(bytes[16..20].try_into().ok()?) as i32;
        if width <= 0 || height <= 0 || width > 8192 || height > 8192 {
            return None;
        }
        let pf_flags = u32::from_le_bytes(bytes[80..84].try_into().ok()?);
        let fourcc = &bytes[84..88];
        let data = &bytes[128..];
        let img: Option<Gd<Image>>;
        if fourcc == b"DXT1" || fourcc == b"DXT3" || fourcc == b"DXT5" {
            let (fmt, block) = match fourcc {
                b"DXT1" => (ImageFormat::DXT1, 8usize),
                b"DXT3" => (ImageFormat::DXT3, 16),
                _ => (ImageFormat::DXT5, 16),
            };
            let size = (width as usize).div_ceil(4) * (height as usize).div_ceil(4) * block;
            if data.len() < size {
                return None;
            }
            img = Image::create_from_data(width, height, false, fmt, &PackedByteArray::from(&data[..size]));
        } else if (pf_flags & 0x40) != 0 {
            // Uncompressed RGB(A): usually 32 bpp BGRA.
            let bpp = u32::from_le_bytes(bytes[88..92].try_into().ok()?) / 8;
            let n = (width as usize) * (height as usize);
            if bpp == 4 && data.len() >= n * 4 {
                let mut rgba = Vec::with_capacity(n * 4);
                for px in data[..n * 4].chunks_exact(4) {
                    rgba.extend_from_slice(&[px[2], px[1], px[0], px[3]]);
                }
                img = Image::create_from_data(width, height, false, ImageFormat::RGBA8, &PackedByteArray::from(&rgba[..]));
            } else if bpp == 3 && data.len() >= n * 3 {
                let mut rgba = Vec::with_capacity(n * 4);
                for px in data[..n * 3].chunks_exact(3) {
                    rgba.extend_from_slice(&[px[2], px[1], px[0], 255]);
                }
                img = Image::create_from_data(width, height, false, ImageFormat::RGBA8, &PackedByteArray::from(&rgba[..]));
            } else {
                return None;
            }
        } else {
            return None;
        }
        let img = img?;
        // Compressed (DXT) images cannot generate mipmaps on the CPU; they stay single-level.
        return ImageTexture::create_from_image(&img);
    }
    if bytes.len() > 8 && &bytes[0..8] == b"\x89PNG\r\n\x1a\n" {
        let mut img = Image::new_gd();
        if img.load_png_from_buffer(&PackedByteArray::from(bytes)) != godot::global::Error::OK {
            return None;
        }
        img.generate_mipmaps();
        return ImageTexture::create_from_image(&img);
    }
    if bytes.len() > 2 && bytes[0] == 0xff && bytes[1] == 0xd8 {
        let mut img = Image::new_gd();
        if img.load_jpg_from_buffer(&PackedByteArray::from(bytes)) != godot::global::Error::OK {
            return None;
        }
        img.generate_mipmaps();
        return ImageTexture::create_from_image(&img);
    }
    None
}

/// Imports one kn5 file as `MeshInstance3D`s under `parent` (one per used material).
pub fn import_kn5(parent: &mut Gd<Node>, path: &std::path::Path, base_name: &str, opaque_cull: CullMode, glossy: bool, stats: &mut ImportStats) -> Result<(), String> {
    let kn5 = Kn5::open(path).map_err(|e| format!("{}: {e}", path.display()))?;
    let mut reader = kn5.reader().map_err(|e| format!("{}: {e}", path.display()))?;

    // Textures: only the diffuse ones some material uses.
    let mut wanted: HashSet<String> = HashSet::new();
    for m in &kn5.materials {
        if let Some(d) = m.diffuse() {
            wanted.insert(d.to_string());
        }
    }
    let mut textures: HashMap<String, Gd<ImageTexture>> = HashMap::new();
    for entry in &kn5.textures {
        let name = entry.name.to_string();
        if !wanted.contains(&name) {
            continue;
        }
        if let Ok(bytes) = reader.texture(entry) {
            if let Some(tex) = make_texture(&bytes) {
                textures.insert(name, tex);
                stats.textures += 1;
            }
        }
    }

    // Materials.
    let mut materials: Vec<Option<Gd<StandardMaterial3D>>> = Vec::with_capacity(kn5.materials.len());
    for m in &kn5.materials {
        let mut mat = StandardMaterial3D::new_gd();
        // Opaque surfaces use the caller's culling (car: back-face culling, so from the
        // cockpit the outer shell is invisible and the interior shows; track: two-sided,
        // its physics-derived meshes do not all share one winding). Alpha-blended /
        // alpha-tested cards are always two-sided.
        mat.set_cull_mode(if m.alpha_blend_mode == 0 && !m.alpha_tested { opaque_cull } else { CullMode::DISABLED });
        mat.set_texture_filter(TextureFilter::LINEAR_WITH_MIPMAPS_ANISOTROPIC);
        // Car paint / glass is glossier than track surfaces.
        mat.set_roughness(if glossy { 0.42 } else { 0.9 });
        mat.set_specular(if glossy { 0.5 } else { 0.15 });
        mat.set_metallic(if glossy { 0.15 } else { 0.0 });
        let mut has_texture = false;
        // `ksMultilayer`: txDiffuse is only the base layer; txMask's R/G/B/A channels blend
        // txDetailR/G/B/A over it (AC's multi-layer track shader: e.g. Spa's huge ground
        // plane is tarmac/soil picked by its mask). Composite the layers on the CPU once.
        if m.shader == "ksMultilayer" {
            if let Some(tex) = build_multilayer(&kn5, &mut reader, m) {
                mat.set_texture(TextureParam::ALBEDO, &tex);
                has_texture = true;
            }
        }
        if !has_texture {
            if let Some(diffuse) = m.diffuse() {
                if let Some(tex) = textures.get(&diffuse.to_string()) {
                    mat.set_texture(TextureParam::ALBEDO, tex);
                    has_texture = true;
                }
            }
        }
        if !has_texture {
            // No texture: a neutral tone, a bit brighter for names that sound like paint.
            mat.set_albedo(Color::from_rgb(0.62, 0.62, 0.62));
        } else {
            mat.set_albedo(Color::WHITE);
        }
        if m.alpha_blend_mode == 1 {
            mat.set_transparency(Transparency::ALPHA);
        } else if m.alpha_tested {
            mat.set_transparency(Transparency::ALPHA_SCISSOR);
            mat.set_alpha_scissor_threshold(0.4);
        }
        // Car glass (ksWindscreen / names with glass/window): AC's shader makes it mostly
        // transparent whatever the texture's alpha is; as a plain alpha material the
        // windscreen is an opaque sheet that blinds the cockpit and dash views.
        if glossy && m.alpha_blend_mode == 1 {
            let n = m.name.game_text().to_ascii_lowercase();
            let s = m.shader.game_text().to_ascii_lowercase();
            if s.contains("windscreen") || n.contains("glass") || n.contains("window") {
                mat.set_albedo(Color::from_rgba(0.92, 0.96, 1.0, 0.08));
            }
        }
        materials.push(Some(mat));
    }

    // AC's grass billboards (shader `ksGrass`) take their colour from the shader, the
    // texture is only a mask; rendered as albedo they would be opaque pale sheets.
    // `top-ext` is CSP's far-terrain overlay plane (a single sheet ~9 km across laid over the
    // whole map); its masked multi-layer look does not survive a plain import and it would
    // hide the real track, so it is left out.
    let skip_material: Vec<bool> = kn5.materials.iter().map(|m| m.shader == "ksGrass" || m.name == "top-ext").collect();

    // Geometry: split nodes into static (world matrix baked into vertices) and animatable
    // (kept as separate Node3D + MeshInstance3D children with local transform, so GDScript can
    // rotate them at runtime — steering wheel, shifter, driver).
    //
    // `static_groups`: one Group per material, static nodes only.
    // `animatable`: one entry per animatable node (its mesh, local transform, and the part kind).
    struct Group {
        verts: PackedVector3Array,
        normals: PackedVector3Array,
        uvs: PackedVector2Array,
        indices: PackedInt32Array,
        tris: i64,
    }
    let mut static_groups: HashMap<u32, Group> = HashMap::new();
    struct AnimatablePart {
        node_index: usize,
        name: String,
        kind: &'static str,
        local_transform: Transform3D,
        verts: PackedVector3Array,
        normals: PackedVector3Array,
        uvs: PackedVector2Array,
        indices: PackedInt32Array,
    }
    let mut animatable: Vec<AnimatablePart> = Vec::new();

    for (node_index, node) in kn5.nodes.iter().enumerate() {
        let Some(mesh_info) = &node.mesh else { continue };
        if !node.active || !mesh_info.is_visible || !mesh_info.is_renderable {
            continue;
        }
        if mesh_info.vertex_count == 0 || mesh_info.index_count < 3 {
            continue;
        }
        if skip_material.get(mesh_info.material_id as usize).copied().unwrap_or(false) {
            continue;
        }

        let kind = classify_animatable(&node.name.game_text());
        let Ok(vertices) = reader.vertices(mesh_info) else { continue };
        let Ok(indices) = reader.indices(mesh_info) else { continue };

        // Build the local transform from the node's own matrix (row-vector convention).
        let local_transform = ac_axes_to_godot_transform(matrix_to_transform3d(&node.matrix));

        let vcount = vertices.len();

        // Build the part's vertex/index arrays using the node's local matrix.
        // Keep the RAW vertex position/normal (node-local space). Each path below applies
        // its own matrix and does the AC->Godot axis flip exactly once (no double flip).
        let mut verts_raw = PackedVector3Array::new();
        let mut normals_raw = PackedVector3Array::new();
        let mut uvs = PackedVector2Array::new();
        for v in &vertices {
            verts_raw.push(Vector3::new(v.position[0], v.position[1], v.position[2]));
            normals_raw.push(Vector3::new(v.normal[0], v.normal[1], v.normal[2]));
            uvs.push(Vector2::new(v.uv[0], v.uv[1]));
        }

        if let Some(kind) = kind {
            // Animatable: transform by the node's local matrix, flip AC->Godot axes once.
            // The GDScript side rotates the resulting Node3D at runtime.
            let mut verts = PackedVector3Array::new();
            let mut normals = PackedVector3Array::new();
            for i in 0..verts_raw.len() {
                let rv = verts_raw.get(i).unwrap();
                let nv = normals_raw.get(i).unwrap();
                let p = apply_point(&node.matrix, [rv.x, rv.y, rv.z]);
                let mut n = apply_dir(&node.matrix, [nv.x, nv.y, nv.z]);
                let len = (n[0] * n[0] + n[1] * n[1] + n[2] * n[2]).sqrt();
                if len > 1e-9 {
                    n = [n[0] / len, n[1] / len, n[2] / len];
                } else {
                    n = [0.0, 1.0, 0.0];
                }
                verts.push(Vector3::new(-p[0], p[1], -p[2]));
                normals.push(Vector3::new(-n[0], n[1], -n[2]));
            }
            let mut part_indices = PackedInt32Array::new();
            let mut t = 0usize;
            while t + 2 < indices.len() {
                let (a, b, c) = (indices[t] as usize, indices[t + 1] as usize, indices[t + 2] as usize);
                t += 3;
                if a >= vcount || b >= vcount || c >= vcount {
                    continue;
                }
                part_indices.push(a as i32);
                part_indices.push(b as i32);
                part_indices.push(c as i32);
            }
            animatable.push(AnimatablePart {
                node_index,
                name: node.name.game_text().to_string(),
                kind,
                local_transform,
                verts,
                normals,
                uvs,
                indices: part_indices,
            });
            stats.animatable_nodes.push(format!("{} ({})", node.name.game_text(), kind));
            continue;
        }

        // Static node: bake world matrix into vertices and group by material.
        let world = kn5.world_matrix(node_index);
        let group = static_groups.entry(mesh_info.material_id).or_insert_with(|| Group {
            verts: PackedVector3Array::new(),
            normals: PackedVector3Array::new(),
            uvs: PackedVector2Array::new(),
            indices: PackedInt32Array::new(),
            tris: 0,
        });
        let base = group.verts.len() as i32;
        for i in 0..verts_raw.len() {
            let rv = verts_raw.get(i).unwrap();
            let nv = normals_raw.get(i).unwrap();
            let p = apply_point(&world, [rv.x, rv.y, rv.z]);
            let mut n = apply_dir(&world, [nv.x, nv.y, nv.z]);
            let len = (n[0] * n[0] + n[1] * n[1] + n[2] * n[2]).sqrt();
            let n = if len > 1e-9 {
                [n[0] / len, n[1] / len, n[2] / len]
            } else {
                [0.0, 1.0, 0.0]
            };
            group.verts.push(Vector3::new(-p[0], p[1], -p[2]));
            group.normals.push(Vector3::new(-n[0], n[1], -n[2]));
        }
        for i in 0..uvs.len() {
            group.uvs.push(uvs.get(i).unwrap());
        }
        let mut t = 0usize;
        while t + 2 < indices.len() {
            let (a, b, c) = (indices[t] as usize, indices[t + 1] as usize, indices[t + 2] as usize);
            t += 3;
            if a >= vcount || b >= vcount || c >= vcount {
                continue;
            }
            group.indices.push(base + a as i32);
            group.indices.push(base + b as i32);
            group.indices.push(base + c as i32);
            group.tris += 1;
        }
        stats.meshes += 1;
    }

    // Static geometry: one ArrayMesh + MeshInstance3D per material that has geometry.
    let mut group_list: Vec<(u32, Group)> = static_groups.into_iter().filter(|(_, g)| !g.indices.is_empty()).collect();
    group_list.sort_by_key(|(id, _)| *id);
    for (material_id, group) in group_list {
        let Some(mat) = materials.get_mut(material_id as usize).and_then(|m| m.take()) else { continue };
        let mut arrays = VarArray::new();
        arrays.resize(13, &Variant::nil());
        arrays.set(0, &Variant::from(group.verts));
        arrays.set(1, &Variant::from(group.normals));
        arrays.set(4, &Variant::from(group.uvs));
        arrays.set(12, &Variant::from(group.indices));
        let mut mesh = ArrayMesh::new_gd();
        mesh.add_surface_from_arrays(PrimitiveType::TRIANGLES, &arrays);
        let mut mi = MeshInstance3D::new_alloc();
        let mat_name = kn5.materials.get(material_id as usize).map(|m| m.name.to_string()).unwrap_or_default();
        mi.set_name(&StringName::from(format!("{base_name}_{mat_name}").as_str()));
        mi.set_mesh(&mesh);
        mi.set_material_override(&mat);
        parent.add_child(&mi);
        stats.tris += group.tris;
        stats.materials += 1;
    }

    // Animatable parts: one Node3D (local transform preserved) per kn5 node, with one
    // MeshInstance3D per material used by that node. The Node3D is what GDScript rotates.
    //
    // We group the animatable parts by (node_index, material_id) so a node that uses multiple
    // materials still gets one Node3D parent with several MeshInstance3D children.
    use std::collections::BTreeMap;
    let mut by_node: BTreeMap<usize, Vec<(u32, &AnimatablePart)>> = BTreeMap::new();
    for part in &animatable {
        // A single kn5 mesh node uses exactly one material; the `Groups` approach grouped by
        // material, but for animatable parts we keep one Node3D per kn5 node. The material_id
        // is stored on the AnimatablePart via the original mesh info (we re-derive it from the
        // kn5 node's mesh).
        //
        // For simplicity here: each animatable kn5 node has exactly one material (its mesh's
        // material_id). We collect them all under the same node_index.
        //
        // (If a kn5 node ever had multiple materials, the vertex/index arrays would have been
        // split during the geometry pass. In practice AC car kn5s have one material per node.)
        let mat_id = kn5.nodes[part.node_index].mesh.as_ref().map(|m| m.material_id).unwrap_or(0);
        by_node.entry(part.node_index).or_default().push((mat_id, part));
    }
    for (node_index, parts) in by_node {
        let Some(kn5_node) = kn5.nodes.get(node_index) else { continue };
        let local_transform = ac_axes_to_godot_transform(matrix_to_transform3d(&kn5_node.matrix));
        let node_name = kn5_node.name.game_text();
        // One Node3D for this kn5 node; children are MeshInstance3Ds (one per material).
        let mut node3d = Node3D::new_gd();
        node3d.set_name(&StringName::from(format!("{base_name}_{node_name}").as_str()));
        node3d.set_transform(local_transform);
        parent.add_child(&node3d);

        // Group parts by material (usually just one).
        let mut by_mat: BTreeMap<u32, Vec<&AnimatablePart>> = BTreeMap::new();
        for (mat_id, part) in parts {
            by_mat.entry(mat_id).or_default().push(part);
        }
        for (mat_id, mat_parts) in by_mat {
            // Merge all parts with the same material into one ArrayMesh.
            let mut verts = PackedVector3Array::new();
            let mut normals = PackedVector3Array::new();
            let mut uvs = PackedVector2Array::new();
            let mut indices = PackedInt32Array::new();
            let mut tris = 0i64;
            for part in &mat_parts {
                let base = verts.len() as i32;
                for i in 0..part.verts.len() { verts.push(part.verts.get(i).unwrap()); }
                for i in 0..part.normals.len() { normals.push(part.normals.get(i).unwrap()); }
                for i in 0..part.uvs.len() { uvs.push(part.uvs.get(i).unwrap()); }
                let mut t = 0usize;
                while t + 2 < part.indices.len() {
                    let a = part.indices[t] as i32;
                    let b = part.indices[t + 1] as i32;
                    let c = part.indices[t + 2] as i32;
                    t += 3;
                    indices.push(base + a);
                    indices.push(base + b);
                    indices.push(base + c);
                    tris += 1;
                }
            }
            let Some(mat) = materials.get_mut(mat_id as usize).and_then(|m| m.take()) else { continue };
            let mut arrays = VarArray::new();
            arrays.resize(13, &Variant::nil());
            arrays.set(0, &Variant::from(verts));
            arrays.set(1, &Variant::from(normals));
            arrays.set(4, &Variant::from(uvs));
            arrays.set(12, &Variant::from(indices));
            let mut mesh = ArrayMesh::new_gd();
            mesh.add_surface_from_arrays(PrimitiveType::TRIANGLES, &arrays);
            let mut mi = MeshInstance3D::new_alloc();
            let mat_name = kn5.materials.get(mat_id as usize).map(|m| m.name.to_string()).unwrap_or_default();
            mi.set_name(&StringName::from(format!("{base_name}_{node_name}_{mat_name}").as_str()));
            mi.set_mesh(&mesh);
            mi.set_material_override(&mat);
            node3d.add_child(&mi);
            stats.tris += tris;
            stats.materials += 1;
        }
    }
    Ok(())
}


// ---------------------------------------------------------------------------------------------
// DDS decoding + ksMultilayer compositing (CPU, once per material)

fn rgb565(c: u16) -> [u8; 3] {
    let r = ((c >> 11) & 0x1f) as u32;
    let g = ((c >> 5) & 0x3f) as u32;
    let b = (c & 0x1f) as u32;
    [((r << 3) | (r >> 2)) as u8, ((g << 2) | (g >> 4)) as u8, ((b << 3) | (b >> 2)) as u8]
}

/// DDS (DXT1 / DXT3 / DXT5 / uncompressed 32 bpp BGRA) -> RGBA8, first mip only.
fn decode_dds_rgba(bytes: &[u8]) -> Option<(usize, usize, Vec<u8>)> {
    if bytes.len() < 128 || &bytes[0..4] != b"DDS " {
        return None;
    }
    let h = u32::from_le_bytes(bytes[12..16].try_into().ok()?) as usize;
    let w = u32::from_le_bytes(bytes[16..20].try_into().ok()?) as usize;
    if w == 0 || h == 0 || w > 4096 || h > 4096 {
        return None;
    }
    let pf_flags = u32::from_le_bytes(bytes[80..84].try_into().ok()?);
    let fourcc = &bytes[84..88];
    let data = &bytes[128..];
    let mut out = vec![0u8; w * h * 4];
    if fourcc == b"DXT1" || fourcc == b"DXT3" || fourcc == b"DXT5" {
        let block = if fourcc == b"DXT1" { 8 } else { 16 };
        let bw = w.div_ceil(4);
        let bh = h.div_ceil(4);
        if data.len() < bw * bh * block {
            return None;
        }
        for by in 0..bh {
            for bx in 0..bw {
                let b = &data[(by * bw + bx) * block..];
                let (alpha, cbytes): ([u8; 16], &[u8]) = if fourcc == b"DXT1" {
                    ([255u8; 16], &b[0..8])
                } else if fourcc == b"DXT3" {
                    let mut a = [0u8; 16];
                    for (i, slot) in a.iter_mut().enumerate() {
                        let nib = b[i / 2];
                        let v = if i % 2 == 0 { nib & 0x0f } else { nib >> 4 };
                        *slot = v * 17;
                    }
                    (a, &b[8..16])
                } else {
                    let a0 = b[0] as i32;
                    let a1 = b[1] as i32;
                    let mut tab = [0i32; 8];
                    tab[0] = a0;
                    tab[1] = a1;
                    if a0 > a1 {
                        for i in 1..7i32 {
                            tab[i as usize + 1] = ((7 - i) * a0 + i * a1) / 7;
                        }
                    } else {
                        for i in 1..5i32 {
                            tab[i as usize + 1] = ((5 - i) * a0 + i * a1) / 5;
                        }
                        tab[6] = 0;
                        tab[7] = 255;
                    }
                    let mut bits = 0u64;
                    for i in 0..6 {
                        bits |= (b[2 + i] as u64) << (8 * i);
                    }
                    let mut a = [0u8; 16];
                    for (i, slot) in a.iter_mut().enumerate() {
                        *slot = tab[((bits >> (3 * i)) & 7) as usize] as u8;
                    }
                    (a, &b[8..16])
                };
                let c0 = u16::from_le_bytes([cbytes[0], cbytes[1]]);
                let c1 = u16::from_le_bytes([cbytes[2], cbytes[3]]);
                let p0 = rgb565(c0);
                let p1 = rgb565(c1);
                let transparent_mode = fourcc == b"DXT1" && c0 <= c1;
                let mut pal = [[0u8; 4]; 4];
                pal[0] = [p0[0], p0[1], p0[2], 255];
                pal[1] = [p1[0], p1[1], p1[2], 255];
                if !transparent_mode {
                    for k in 0..3 {
                        pal[2][k] = ((2 * p0[k] as u16 + p1[k] as u16) / 3) as u8;
                        pal[3][k] = ((p0[k] as u16 + 2 * p1[k] as u16) / 3) as u8;
                    }
                    pal[2][3] = 255;
                    pal[3][3] = 255;
                } else {
                    for k in 0..3 {
                        pal[2][k] = ((p0[k] as u16 + p1[k] as u16) / 2) as u8;
                    }
                    pal[2][3] = 255;
                    pal[3] = [0, 0, 0, 0];
                }
                let mut idx_bits = 0u32;
                for i in 0..4 {
                    idx_bits |= (cbytes[4 + i] as u32) << (8 * i);
                }
                for py in 0..4 {
                    for px in 0..4 {
                        let tx = bx * 4 + px;
                        let ty = by * 4 + py;
                        if tx >= w || ty >= h {
                            continue;
                        }
                        let k = py * 4 + px;
                        let code = ((idx_bits >> (2 * k)) & 3) as usize;
                        let p = pal[code];
                        let o = (ty * w + tx) * 4;
                        out[o] = p[0];
                        out[o + 1] = p[1];
                        out[o + 2] = p[2];
                        out[o + 3] = if fourcc == b"DXT1" { p[3] } else { alpha[k] };
                    }
                }
            }
        }
        return Some((w, h, out));
    }
    if (pf_flags & 0x40) != 0 && data.len() >= w * h * 4 {
        for i in 0..w * h {
            out[i * 4] = data[i * 4 + 2];
            out[i * 4 + 1] = data[i * 4 + 1];
            out[i * 4 + 2] = data[i * 4];
            out[i * 4 + 3] = data[i * 4 + 3];
        }
        return Some((w, h, out));
    }
    None
}

fn rgba_texture(w: usize, h: usize, data: &[u8]) -> Option<Gd<ImageTexture>> {
    let img = Image::create_from_data(w as i32, h as i32, false, ImageFormat::RGBA8, &PackedByteArray::from(data))?;
    ImageTexture::create_from_image(&img)
}

fn slot_bytes(kn5: &Kn5, reader: &mut Kn5Reader, m: &Material, slot: &str) -> Option<Vec<u8>> {
    let t = m.textures.iter().find(|t| t.name == slot)?;
    let entry = kn5.texture(t.texture.as_bytes())?;
    reader.texture(entry).ok()
}

/// AC's `ksMultilayer`: base = txDiffuse, layers txDetailR/G/B/A blended over the base by
/// the txMask channels (multiplied by the multR/G/B/A properties).
fn build_multilayer(kn5: &Kn5, reader: &mut Kn5Reader, m: &Material) -> Option<Gd<ImageTexture>> {
    let (w, h, base) = decode_dds_rgba(&slot_bytes(kn5, reader, m, "txDiffuse")?)?;
    let mult = |name: &str| m.property(name).map(|p| p.value).unwrap_or(1.0);
    let mask = slot_bytes(kn5, reader, m, "txMask").and_then(|b| decode_dds_rgba(&b));
    let Some((mw, mh, mdata)) = mask else {
        return rgba_texture(w, h, &base);
    };
    let dr = slot_bytes(kn5, reader, m, "txDetailR").and_then(|b| decode_dds_rgba(&b));
    let dg = slot_bytes(kn5, reader, m, "txDetailG").and_then(|b| decode_dds_rgba(&b));
    let db = slot_bytes(kn5, reader, m, "txDetailB").and_then(|b| decode_dds_rgba(&b));
    let da = slot_bytes(kn5, reader, m, "txDetailA").and_then(|b| decode_dds_rgba(&b));
    let (m_r, m_g, m_b, m_a) = (mult("multR"), mult("multG"), mult("multB"), mult("multA"));
    let sample = |d: &Option<(usize, usize, Vec<u8>)>, x: usize, y: usize| -> [f32; 3] {
        match d {
            Some((dw, dh, dd)) => {
                let di = ((y % dh) * dw + (x % dw)) * 4;
                [dd[di] as f32 / 255.0, dd[di + 1] as f32 / 255.0, dd[di + 2] as f32 / 255.0]
            }
            None => [0.0; 3],
        }
    };
    let mut out = vec![0u8; w * h * 4];
    for y in 0..h {
        for x in 0..w {
            let i = (y * w + x) * 4;
            let mi = ((y % mh) * mw + (x % mw)) * 4;
            let mr = (mdata[mi] as f32 / 255.0) * m_r;
            let mg = (mdata[mi + 1] as f32 / 255.0) * m_g;
            let mb = (mdata[mi + 2] as f32 / 255.0) * m_b;
            let ma = (mdata[mi + 3] as f32 / 255.0) * m_a;
            let k = (1.0 - (mr + mg + mb + ma).min(1.0)).max(0.0);
            let lr = sample(&dr, x, y);
            let lg = sample(&dg, x, y);
            let lb = sample(&db, x, y);
            let la = sample(&da, x, y);
            for c in 0..3 {
                let v = base[i + c] as f32 / 255.0 * k + lr[c] * mr + lg[c] * mg + lb[c] * mb + la[c] * ma;
                out[i + c] = (v.clamp(0.0, 1.0) * 255.0) as u8;
            }
            out[i + 3] = 255;
        }
    }
    rgba_texture(w, h, &out)
}
