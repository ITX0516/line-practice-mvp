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
use godot::classes::base_material_3d::{CullMode, TextureParam, Transparency};
use godot::classes::image::Format as ImageFormat;
use godot::classes::mesh::PrimitiveType;
use godot::classes::{ArrayMesh, Image, ImageTexture, MeshInstance3D, Node, StandardMaterial3D};
use godot::obj::NewGd;
use godot::prelude::*;
use rustyac_content::kn5::{Kn5, Matrix};

/// Running totals of one or more imported kn5 files.
#[derive(Default, Clone, Copy)]
pub struct ImportStats {
    pub tris: i64,
    pub meshes: usize,
    pub materials: usize,
    pub textures: usize,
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
pub fn import_kn5(parent: &mut Gd<Node>, path: &std::path::Path, base_name: &str, opaque_cull: CullMode, stats: &mut ImportStats) -> Result<(), String> {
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
        mat.set_roughness(0.9);
        mat.set_specular(0.2);
        mat.set_metallic(0.0);
        let mut has_texture = false;
        if let Some(diffuse) = m.diffuse() {
            if let Some(tex) = textures.get(&diffuse.to_string()) {
                mat.set_texture(TextureParam::ALBEDO, tex);
                has_texture = true;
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
        materials.push(Some(mat));
    }

    // AC's grass billboards (shader `ksGrass`) take their colour from the shader, the
    // texture is only a mask; rendered as albedo they would be opaque pale sheets.
    let skip_material: Vec<bool> = kn5.materials.iter().map(|m| m.shader == "ksGrass").collect();

    // Geometry: group every mesh node by material id, baking the node world matrix.
    struct Group {
        verts: PackedVector3Array,
        normals: PackedVector3Array,
        uvs: PackedVector2Array,
        indices: PackedInt32Array,
        tris: i64,
    }
    let mut groups: HashMap<u32, Group> = HashMap::new();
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
        let world = kn5.world_matrix(node_index);
        let Ok(vertices) = reader.vertices(mesh_info) else { continue };
        let Ok(indices) = reader.indices(mesh_info) else { continue };
        let group = groups.entry(mesh_info.material_id).or_insert_with(|| Group {
            verts: PackedVector3Array::new(),
            normals: PackedVector3Array::new(),
            uvs: PackedVector2Array::new(),
            indices: PackedInt32Array::new(),
            tris: 0,
        });
        let base = group.verts.len() as i32;
        let vcount = vertices.len();
        for v in &vertices {
            let p = apply_point(&world, v.position);
            let mut n = apply_dir(&world, v.normal);
            let len = (n[0] * n[0] + n[1] * n[1] + n[2] * n[2]).sqrt();
            if len > 1e-9 {
                n = [n[0] / len, n[1] / len, n[2] / len];
            } else {
                n = [0.0, 1.0, 0.0];
            }
            // AC -> Godot: flip Z (position and normal).
            group.verts.push(Vector3::new(p[0], p[1], -p[2]));
            group.normals.push(Vector3::new(n[0], n[1], -n[2]));
            group.uvs.push(Vector2::new(1.0 - v.uv[0], v.uv[1]));
        }
        let mut t = 0usize;
        while t + 2 < indices.len() {
            let (a, b, c) = (indices[t] as usize, indices[t + 1] as usize, indices[t + 2] as usize);
            t += 3;
            if a >= vcount || b >= vcount || c >= vcount {
                continue;
            }
            // Reflecting Z flips the winding: emit a, c, b.
            group.indices.push(base + a as i32);
            group.indices.push(base + c as i32);
            group.indices.push(base + b as i32);
            group.tris += 1;
        }
        stats.meshes += 1;
    }

    // One ArrayMesh + MeshInstance3D per material that has geometry.
    let mut group_list: Vec<(u32, Group)> = groups.into_iter().filter(|(_, g)| !g.indices.is_empty()).collect();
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
    Ok(())
}
