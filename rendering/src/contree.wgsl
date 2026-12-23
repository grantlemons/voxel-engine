struct Camera {
    rotation_matrix: mat4x4f,
    position: vec3f,
    size: vec2u,
    fov: f32,
}

struct ContreeLeaf {
    contains: array<u32, 2>,
    light: array<u32, 2>,
    children: array<u32, 16>,
}

struct ContreeInner {
    contains: array<u32, 2>,
    leaf: array<u32, 2>,
    light: array<u32, 2>,
    children: array<u32, 64>,
}

struct ContreeData {
    size: u32,
    root_addr: u32,
    center_offset: vec3f,
}

struct Material {
    color: vec4f,
    reflectivity: f32,
}

struct World {
    camera: Camera,
    contree: ContreeData,
}

@group(0) @binding(0)
var<storage, read> inners: array<ContreeInner>;
@group(0) @binding(1)
var<storage, read> leaves: array<ContreeLeaf>;
@group(0) @binding(2)
var<storage, read> materials: array<Material>;

var<push_constant> world: World;

@vertex
fn vs_main(@builtin(vertex_index) index: u32) -> @builtin(position) vec4f {
    // create a big triangle that covers the whole screen
    let pos = array(vec2f(-1.0, 3.0), vec2f(3.0, -1.0), vec2f(-1.0, -1.0));

    return vec4f(pos[index], 0.0, 1.0);
}

@fragment
fn fs_main(@builtin(position) in: vec4f) -> @location(0) vec4f {
    let size = vec2f(world.camera.size);

    if in.x < 0 || in.y < 0 || in.x > size.x || in.y > size.y {
        return vec4f(0.);
    }
    let pix = vec2f(in.x, size.y - in.y);

    // distance between the ray origin and screen based on fov
    let screen_dist = (size.x / 2) / tan(radians(world.camera.fov / 2));

    // direction vector to screen pixel from origin
    let pixel_dir = normalize(vec3f(pix.x - (size.x / 2.), pix.y - (size.y / 2.), screen_dist));

    let rot_mat = mat3x3f(
            world.camera.rotation_matrix[0].xyz,
            world.camera.rotation_matrix[1].xyz,
            world.camera.rotation_matrix[2].xyz,
        );
    let dir = rot_mat * pixel_dir;

    let hit = raycast(world.camera.position, dir);
    var color: vec3f;
    if hit.valid {
        color = vec3f(0.75);
    }

    let tone_mapped = color / (color + 1.);
    return vec4f(
            color + mix(vec3f(1., 1., 0.), vec3f(0.5, 0, 0.5), f32(hit.iterations) / 10.) * 0.25,
            1.,
        );
}

fn validate_find(pos: vec3f) -> bool {
    let code = morton_code(normalize_coord(pos));
    var next_morton_index = MAX_MORTON_INDEX + 1 - (u32(log2(f32(world.contree.size))) / 2);

    var depth = 0u;
    var parent_address: u32 = world.contree.root_addr;

    if next_morton_index < MAX_MORTON_INDEX {
        let parent = inners[parent_address];
        let index = morton_index(code, next_morton_index);
        let child_addr = parent.children[index];

        let child_exists = check_bit(parent.contains, index);
        let child_leaf = check_bit(parent.leaf, index);
    }

    return true;
}

// raycast to each light source nearby, return an rgb value representing the sum
// of the light brightnesses and colors
fn calculate_brightness(p: vec3f, dir: vec3f) -> vec3f {
    return vec3f(0.);
}

// calculate the color of a hit based on the material and lighting
fn calculate_color(p: vec3f, dir: vec3f, material: u32) -> vec3f {
    return vec3f(0.);
}

fn svo_abs(v: f32) -> f32 {
    if v < 0. {
        return -v - 1.;
    } else {
        return v;
    }
}

fn svo_abs_vector(v: vec3f) -> vec3f {
    return vec3f(svo_abs(v.x), svo_abs(v.y), svo_abs(v.z));
}

fn in_bounds(p: vec3f) -> bool {
    let a = vec3u(round(svo_abs_vector(p - world.contree.center_offset)));
    return max(max(a.x, a.y), a.z) < (world.contree.size >> 1);
}

// convert from a signed coordinate in the range of the contree to an unsigned
// contree-coordinate
fn normalize_coord(p: vec3f) -> vec3u {
    return vec3u(p - world.contree.center_offset + (f32(world.contree.size + 1) / 2.));
}

// interleave a 32bit number with zero to get a 64 bit number
fn interleave(val: u32) -> array<u32, 2> {
    var magic_numbers = array<array<u32, 2>, 5>(
            array(0x001f0000u, 0x0000ffffu),
            array(0x001f0000u, 0xff0000ffu),
            array(0x100f00ffu, 0x0f00f00fu),
            array(0x10c30c30u, 0xc30c30c3u),
            array(0x12492492u, 0x49249249u),
        );

    // only the first 21 bits are used
    var x = array<u32, 2>(0u, val & 0x1fffffu);

    x[0] = x[1] & magic_numbers[0][0];
    x[1] = x[1] & magic_numbers[0][1];

    x[0] = (x[0] | (x[0] << 16u) | (x[1] >> 16u)) & magic_numbers[1][0];
    x[1] = (x[1] | (x[1] << 16u)) & magic_numbers[1][1];

    x[0] = (x[0] | (x[0] << 8u) | (x[1] >> 24u)) & magic_numbers[2][0];
    x[1] = (x[1] | (x[1] << 8u)) & magic_numbers[2][1];

    x[0] = (x[0] | (x[0] << 4u) | (x[1] >> 28u)) & magic_numbers[3][0];
    x[1] = (x[1] | (x[1] << 4u)) & magic_numbers[3][1];

    x[0] = (x[0] | (x[0] << 2u) | (x[1] >> 30u)) & magic_numbers[4][0];
    x[1] = (x[1] | (x[1] << 2u)) & magic_numbers[4][1];

    return x;
}

// calculate the morton code for a normalized coordinate
fn morton_code(p: vec3u) -> array<u32, 2> {
    let x_interleaved = interleave(p.x);
    let x_upper = ((x_interleaved[0] << 2u) | (x_interleaved[1] >> 30u));
    let x_lower = x_interleaved[1] << 2u;

    let y_interleaved = interleave(p.y);
    let y_upper = ((x_interleaved[0] << 1u) | (x_interleaved[1] >> 31u));
    let y_lower = y_interleaved[1] << 1u;

    let z_interleaved = interleave(p.z);

    return array<u32, 2>(
            x_upper | y_upper | z_interleaved[0],
            x_lower | y_lower | z_interleaved[1],
        );
}

const MAX_MORTON_INDEX = 8;
fn morton_index(code: array<u32, 2>, index: u32) -> u32 {
    let upper = (code[0] << (10 + 6 * index)) >> 26; // first 6 bits moved to end
    let lower = (code[1] >> (48 - 6 * index)) & 0x3F; // last 6 bits
    return upper | lower;
}

struct FindResult {
    valid: bool,
    valid_material: bool,
    material: u32, // only meaningful if valid_material is true
    is_leaf: bool,
    leaf_address: u32, // only meaningful if is_leaf is true
    parent_address: u32,
    traversal_code: array<u32, 2>,
    traversal_index: u32,
    depth: u32,
}

fn find(pos: vec3f) -> FindResult {
    let code = morton_code(normalize_coord(pos));
    var next_morton_index = MAX_MORTON_INDEX + 1 - (u32(log2(f32(world.contree.size))) / 2);

    var depth = 0u;
    var parent_address: u32 = world.contree.root_addr;

    while next_morton_index < MAX_MORTON_INDEX {
        let parent = inners[parent_address];
        let index = morton_index(code, next_morton_index);
        let child_addr = parent.children[index];

        let child_exists = check_bit(parent.contains, index);
        let child_leaf = check_bit(parent.leaf, index);

        if child_exists {
            depth += 1;
            next_morton_index += 1;

            // leaf node contains this coordinate
            // this does not mean that something exists at this coordinate
            if child_leaf {
                let leaf = leaves[child_addr];
                let index = morton_index(code, next_morton_index);
                let contains = check_bit(leaf.contains, index);

                return FindResult(
                        true,
                        contains,
                        leaf.children[index],
                        true,
                        child_addr,
                        parent_address,
                        code,
                        next_morton_index,
                        depth + u32(contains),
                    );
            }

            parent_address = child_addr;
        } else {
            return FindResult(
                    true,
                    false,
                    0u,
                    false,
                    0u,
                    parent_address,
                    code,
                    next_morton_index,
                    depth,
                );
        }
    }
    return FindResult(false, false, 0u, false, 0u, 0u, code, next_morton_index, 0u);
}

fn check_bit(val: array<u32, 2>, idx: u32) -> bool {
    return ((select(val[1], val[0], idx < 32) >> (idx % 32)) & 1u) == 1u;
}

struct Hit {
    valid: bool,
    location: vec3f,
    material: u32,
    iterations: u32,
}

// traverse a ray, bouncing a given maximum number of times
fn raycast(pos: vec3f, dir: vec3f) -> Hit {
    let norm_dir = normalize(dir);
    let inv_norm_dir = 1. / norm_dir;
    var p = pos + 0.5 - world.contree.center_offset;
    let dir_pos = max(select(sign(dir), vec3f(0.), dir == vec3f(0.)), vec3f(0.));
    var i: u32 = 1;

    if !in_bounds(p - 0.5 + world.contree.center_offset) {
        let boundary = vec3f(f32(world.contree.size / 2)) * sign(p);
        let boundary_dist = (boundary - p) * inv_norm_dir;
        p += max(max(boundary_dist.x, boundary_dist.y), boundary_dist.z) * norm_dir;
        i += 1;
    }

    var find_p = p + (norm_dir * 0.00001);
    while in_bounds(find_p - 0.5 + world.contree.center_offset) {
        let res = find(find_p - 0.5 + world.contree.center_offset);

        // break if hit solid
        let cidx = morton_index(res.traversal_code, res.traversal_index);
        if res.is_leaf && res.valid_material && res.traversal_index <= MAX_MORTON_INDEX
            && check_bit(leaves[res.leaf_address].contains, cidx)
            && leaves[res.leaf_address].children[cidx] != 0 {
            return Hit(true, p - 0.5 + world.contree.center_offset, res.material, i);
        }

        // When moving in a node, unless you know it has no children, you can only move 1/4 at a time
        var child_size: f32;
        if res.is_leaf
            || ((inners[res.parent_address].contains[1] + inners[res.parent_address].contains[0])
                != 0) {
            child_size = f32(world.contree.size >> ((res.depth + 1) << 1));
        } else {
            child_size = f32(world.contree.size >> (res.depth << 1));
        }

        let boundary = child_size * (floor(find_p / child_size) + dir_pos);

        // Maximum t before hitting boundary on each axis
        let max_t = (boundary - p) * inv_norm_dir;

        let dist = abs(max_t);
        p += min(min(dist.x, dist.y), dist.z) * norm_dir;

        find_p = p + (norm_dir * 0.00001);
        i += 1;
    }

    return Hit(false, vec3f(0.), 0, i);
}
