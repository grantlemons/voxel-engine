use bytemuck::{Pod, Zeroable};
use serde::{Deserialize, Serialize};

mod finding;
mod node_insertion;
mod node_management;
mod raycasting;
pub mod util;

use glam::Vec3;

pub trait GPUBindable: std::fmt::Debug {
    fn write_inner(&self, addr: Addr, data: &[ContreeInner]);
    fn write_leaf(&self, addr: Addr, data: &[ContreeLeaf]);
}

#[derive(Debug, Clone, Default)]
pub struct DummyBinding;
impl GPUBindable for DummyBinding {
    fn write_inner(&self, _: Addr, _: &[ContreeInner]) {}
    fn write_leaf(&self, _: Addr, _: &[ContreeLeaf]) {}
}

// 80 bytes
#[repr(C, align(4))]
#[derive(Debug, Clone, Copy, Pod, Zeroable, Serialize, Deserialize)]
pub struct ContreeLeaf {
    pub contains: u64,
    pub light: u64,
    #[serde(with = "serde_arrays")]
    pub children: [u8; 64],
}

// 280 bytes
#[repr(C, align(4))]
#[derive(Debug, Clone, Copy, Pod, Zeroable, Serialize, Deserialize)]
pub struct ContreeInner {
    pub contains: u64,
    pub leaf: u64,
    pub light: u64,
    #[serde(with = "serde_arrays")]
    pub children: [Addr; 64],
}

#[repr(C, align(16))]
#[derive(Debug, Clone, Copy, bytemuck::Pod, bytemuck::Zeroable, Serialize, Deserialize)]
pub struct Material {
    pub color: [f32; 4],
    pub reflectivity: f32,
    pub padding: [u8; 12],
}

type ChildIndex = u8;

/// Address in terms of data type, not bytes
/// Byte address = Addr * sizeof(node)
pub type Addr = u32;

#[derive(Debug)]
pub struct Contree<T: GPUBindable> {
    pub center_offset: Vec3,
    pub root: Option<Addr>,
    /// Distance from face to face
    pub size: u32,
    pub inners: Vec<ContreeInner>,
    pub leaves: Vec<ContreeLeaf>,
    pub inner_tombstones: Vec<Addr>,
    pub leaf_tombstones: Vec<Addr>,
    pub binding: T,
}

impl Default for Contree<DummyBinding> {
    fn default() -> Self {
        Self::new(DummyBinding)
    }
}

impl<T: GPUBindable> Contree<T> {
    pub fn new(binding: T) -> Self {
        let mut new = Self {
            center_offset: Default::default(),
            root: None,
            size: 16,
            inners: Default::default(),
            leaves: Default::default(),
            inner_tombstones: Default::default(),
            leaf_tombstones: Default::default(),
            binding,
        };
        new.root = Some(new.create_root_node());
        new
    }
}

impl<T: GPUBindable> std::fmt::Display for Contree<T> {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        if let Some(root) = self.root {
            let mut stack = vec![root];

            writeln!(
                f,
                "digraph {{
\tnewrank=true;
\trankdir=LR;"
            )?;
            while let Some(addr) = stack.pop() {
                let cur = self.inners[addr as usize];
                for i in 0..64 {
                    if (cur.contains & (0b1 << i)) != 0 {
                        if (cur.leaf & (0b1 << i)) != 0 {
                            writeln!(
                                f,
                                "\t{} -> \"leaf {}\" [label=<{}>]",
                                addr, cur.children[i], i
                            )?;

                            let leaf_addr = cur.children[i];
                            for j in 0..64 {
                                if (self.leaves[leaf_addr as usize].contains & (0b1 << j)) != 0 {
                                    writeln!(
                                        f,
                                        "\t\"leaf {}\" -> \"mat {}\" [label=<{}>]",
                                        leaf_addr, self.leaves[leaf_addr as usize].children[j], j
                                    )?;
                                }
                            }
                        } else {
                            writeln!(f, "\t{} -> {} [label=<{}>]", addr, cur.children[i], i)?;
                            stack.push(cur.children[i]);
                        }
                    }
                }
            }

            writeln!(f, "}}")
        } else {
            writeln!(f, "Empty contree")
        }
    }
}

#[cfg(test)]
mod tests {
    use glam::{Mat3, Vec2, Vec3};
    use image::ImageBuffer;

    use crate::{Contree, DummyBinding};

    fn create_contree(size: u32, p: Vec3) -> Contree<DummyBinding> {
        assert!(size > 4, "The root node cannot be a leaf!");
        let mut contree = Contree {
            size,
            ..Default::default()
        };
        contree.insert(p, 10);
        contree
    }

    #[test]
    fn render() {
        let mut contree = create_contree(16, Vec3::ZERO);
        contree.insert(Vec3::new(1., 0., 0.), 10);
        contree.insert(Vec3::new(1., 1., 0.), 10);
        contree.insert(Vec3::new(2., 1., 0.), 10);

        let distance = 5.;
        let pos = Vec3::new(2., 1., -distance);

        let img = ImageBuffer::from_fn(1080, 1080, |x, y| {
            let size = Vec2::new(1080., 1080.);
            let fov: f32 = 50.;

            let pix = Vec2::new(x as f32, size.y - y as f32);

            // distance between the ray origin and screen based on fov
            let screen_dist = (size.x / 2.) / (fov / 2.).to_radians().tan();

            // direction vector to screen pixel from origin
            let pixel_dir = Vec3::new(pix.x - (size.x / 2.), pix.y - (size.y / 2.), screen_dist);

            let rotation_matrix = Mat3::default()
                * Mat3::from_rotation_y(-10f32.to_radians())
                * Mat3::from_rotation_x(10f32.to_radians());
            let dir = rotation_matrix * pixel_dir;

            if contree.raycast(pos, dir).is_some() {
                image::Rgb([255, 255, 255])
            } else {
                image::Rgb([0, 0, 0])
            }
        });
        image::save_buffer_with_format(
            "image.png",
            &img,
            1080,
            1080,
            image::ColorType::Rgb8,
            image::ImageFormat::Png,
        )
        .unwrap();
    }
}
