//! WorldEditCUI's messages, regions and their lines, without the game.
//! Derived from WorldEditCUI, Copyright (c) 2011-2024 WorldEditCUI team and contributors, EPL-2.0.

use std::collections::BTreeMap;

type Point = [f64; 3];

/// `ConfiguredColour`, RGBA.
pub const CUBOID_GRID: u32 = 0xCC4C_4CCC;
pub const CUBOID_BOX: u32 = 0xCC33_33CC;
pub const CUBOID_POINT_1: u32 = 0x33CC_33CC;
pub const CUBOID_POINT_2: u32 = 0x3333_CCCC;
pub const POLY_GRID: u32 = 0xCC33_33CC;
pub const POLY_BOX: u32 = 0xCC4C_4CCC;
pub const POLY_POINT: u32 = 0x33CC_CCCC;
pub const ELLIPSOID_GRID: u32 = 0xCC4C_4CCC;
pub const ELLIPSOID_CENTRE: u32 = 0xCCCC_33CC;
pub const CYLINDER_GRID: u32 = 0xCC33_33CC;
pub const CYLINDER_BOX: u32 = 0xCC4C_4CCC;
pub const CYLINDER_CENTRE: u32 = 0xCC33_CCCC;

const PADDING: f64 = 0.03;
/// Keeps lines off the blocks' faces.
const OFFSET: f64 = 0.001;
const CULL_RANGE: f64 = 128.0;
const SKIP_THRESHOLD: f64 = 0.25;

#[derive(Clone, Debug, PartialEq)]
enum Shape {
    Cuboid { points: [Option<Point>; 2] },
    Polygon { points: Vec<Option<[i32; 2]>>, min: i32, max: i32 },
    Ellipsoid { centre: Option<[i32; 3]>, radii: Option<Point> },
    Cylinder { centre: Option<[i32; 3]>, radius: [f64; 2], min: i32, max: i32 },
    Polyhedron { vertices: Vec<Option<Point>>, faces: Vec<Vec<usize>> },
}

#[derive(Clone, Debug, PartialEq)]
pub struct Region {
    shape: Shape,
    /// `col`: box, grid, first and second point.
    colours: [Option<u32>; 4],
    spacing: f64,
}

/// The player's selection, and those a server draws besides it (`+` messages).
#[derive(Default)]
pub struct Selections {
    own: Option<Region>,
    multi: BTreeMap<String, Region>,
    active: Option<String>,
}

pub struct Line {
    pub from: Point,
    pub to: Point,
    /// RGBA.
    pub colour: u32,
}

fn whole(text: &str) -> Option<i32> {
    number(text).map(|v| v as i32)
}

fn number(text: &str) -> Option<f64> {
    text.parse::<f64>().ok().filter(|v| v.is_finite() && v.abs() < 1e8)
}

fn put<T>(list: &mut Vec<Option<T>>, id: usize, value: T) {
    // WorldEdit's own limit is far lower; this one only stops nonsense.
    if id < 10_000 {
        if list.len() <= id {
            list.resize_with(id + 1, || None);
        }
        list[id] = Some(value);
    }
}

impl Region {
    fn new(kind: &str) -> Option<Self> {
        let shape = match kind {
            "cuboid" => Shape::Cuboid { points: [None; 2] },
            "polygon2d" => Shape::Polygon { points: Vec::new(), min: 0, max: 0 },
            "ellipsoid" => Shape::Ellipsoid { centre: None, radii: None },
            "cylinder" => Shape::Cylinder { centre: None, radius: [0.0; 2], min: 0, max: 0 },
            "polyhedron" => Shape::Polyhedron { vertices: Vec::new(), faces: Vec::new() },
            _ => return None,
        };
        Some(Self { shape, colours: [None; 4], spacing: 1.0 })
    }

    fn message(&mut self, kind: &str, args: &[&str]) -> Option<()> {
        let n = |i: usize| args.get(i).copied().and_then(number);
        let w = |i: usize| args.get(i).copied().and_then(whole);
        match (kind, &mut self.shape) {
            ("p", Shape::Cuboid { points }) => *points.get_mut(usize::try_from(w(0)?).ok()?)? = Some([n(1)?, n(2)?, n(3)?]),
            ("p", Shape::Polyhedron { vertices, .. }) => put(vertices, usize::try_from(w(0)?).ok()?, [n(1)?, n(2)?, n(3)?]),
            ("p2", Shape::Polygon { points, .. }) => put(points, usize::try_from(w(0)?).ok()?, [w(1)?, w(2)?]),
            ("e", Shape::Ellipsoid { centre, radii }) => match w(0)? {
                0 => *centre = Some([w(1)?, w(2)?, w(3)?]),
                1 => *radii = Some([n(1)?, n(2)?, n(3)?]),
                _ => {}
            },
            ("cyl", Shape::Cylinder { centre, radius, .. }) => {
                *centre = Some([w(0)?, w(1)?, w(2)?]);
                *radius = [n(3)?, n(4)?];
            }
            ("mm", Shape::Polygon { min, max, .. } | Shape::Cylinder { min, max, .. }) => (*min, *max) = (w(0)?, w(1)?),
            ("poly", Shape::Polyhedron { faces, .. }) if faces.len() < 10_000 => {
                faces.push(args.iter().map(|a| whole(a).and_then(|i| usize::try_from(i).ok())).collect::<Option<_>>()?);
            }
            ("col", _) => {
                for (slot, text) in self.colours.iter_mut().zip(args) {
                    let hex = text.trim_start_matches('#');
                    *slot = u32::from_str_radix(hex, 16).ok().map(|c| if hex.len() <= 6 { c << 8 | 0xCC } else { c });
                }
            }
            ("grid", _) => self.spacing = n(0)?,
            _ => {}
        }
        Some(())
    }

    pub fn lines(&self, camera: Point, out: &mut Vec<Line>) {
        let colour = |slot: usize, default: u32| self.colours[slot].unwrap_or(default);
        match &self.shape {
            Shape::Cuboid { points } => {
                if let [Some(a), Some(b)] = points {
                    let low = std::array::from_fn(|i| a[i].min(b[i]) - OFFSET);
                    let high = std::array::from_fn(|i| a[i].max(b[i]) + 1.0 + OFFSET);
                    grid(low, high, self.spacing, camera, colour(1, CUBOID_GRID), out);
                    cube(low, high, colour(0, CUBOID_BOX), out);
                }
                for (point, c) in points.iter().zip([colour(2, CUBOID_POINT_1), colour(3, CUBOID_POINT_2)]) {
                    if let Some(p) = point {
                        block(*p, c, out);
                    }
                }
            }
            Shape::Polygon { points, min, max } => {
                let (low, high) = (f64::from(*min), f64::from(*max) + 1.0);
                let corners: Vec<[f64; 2]> = points.iter().flatten().map(|p| [f64::from(p[0]) + 0.5, f64::from(p[1]) + 0.5]).collect();
                for &[x, z] in &corners {
                    cube([x - 0.5 - PADDING, low - PADDING, z - 0.5 - PADDING], [x + 0.5 + PADDING, high + PADDING, z + 0.5 + PADDING], colour(0, POLY_POINT), out);
                    line([x, low + PADDING, z], [x, high + PADDING, z], colour(0, POLY_BOX), out);
                }
                for y in *min..=(*max + 1).min(*min + 4096) {
                    ring(corners.iter().map(|&[x, z]| [x, f64::from(y) + PADDING, z]), colour(1, POLY_GRID), out);
                }
            }
            Shape::Ellipsoid { centre, radii } => {
                let Some(c) = centre.map(|c| c.map(f64::from)) else { return };
                block(c, colour(1, ELLIPSOID_CENTRE), out);
                let Some(r) = radii.filter(|r| r.iter().all(|r| (0.0..=2048.0).contains(r))) else { return };
                let middle = c.map(|v| v + 0.5);
                // Rings across each axis, one a block.
                for axis in 0..3 {
                    let (u, v) = ((axis + 1) % 3, (axis + 2) % 3);
                    let reach = r[axis].floor() as i32;
                    for step in -reach..=reach {
                        let share = if r[axis] > 0.0 { f64::from(step) / r[axis] } else { 0.0 };
                        let size = (1.0 - share * share).max(0.0).sqrt();
                        ring(
                            (0..40).map(|i| {
                                let angle = f64::from(i) * std::f64::consts::TAU / 40.0;
                                let mut p = middle;
                                p[axis] += f64::from(step);
                                p[u] += r[u] * size * angle.cos();
                                p[v] += r[v] * size * angle.sin();
                                p
                            }),
                            colour(0, ELLIPSOID_GRID),
                            out,
                        );
                    }
                }
            }
            Shape::Cylinder { centre, radius: [rx, rz], min, max } => {
                let Some(c) = centre.map(|c| c.map(f64::from)) else { return };
                block(c, colour(2, CYLINDER_CENTRE), out);
                if !(0.0..=2048.0).contains(rx) || !(0.0..=2048.0).contains(rz) {
                    return;
                }
                let (low, high) = if *min == 0 || *max == 0 { (c[1] as i32, c[1] as i32) } else { (*min, *max) };
                let high = high.min(low + 4096) + 1;
                let (x, z) = (c[0] + 0.5, c[2] + 0.5);
                for y in low..=high {
                    let edge = y == low || y == high;
                    ring(
                        (0..75).map(|i| {
                            let angle = f64::from(i) * std::f64::consts::TAU / 75.0;
                            [x + rx * angle.cos(), f64::from(y), z + rz * angle.sin()]
                        }),
                        if edge { colour(0, CYLINDER_BOX) } else { colour(1, CYLINDER_GRID) },
                        out,
                    );
                }
                let (low, high, c) = (f64::from(low), f64::from(high), colour(1, CYLINDER_GRID));
                let across = |at: f64, radius: f64| (1.0 - (at / radius).powi(2)).max(0.0).sqrt();
                for step in -(rx.floor() as i32)..=rx.floor() as i32 {
                    let (at, w) = (f64::from(step), rz * across(f64::from(step), rx.max(1e-9)));
                    ring([[x + at, high, z + w], [x + at, high, z - w], [x + at, low, z - w], [x + at, low, z + w]].into_iter(), c, out);
                }
                for step in -(rz.floor() as i32)..=rz.floor() as i32 {
                    let (at, w) = (f64::from(step), rx * across(f64::from(step), rz.max(1e-9)));
                    ring([[x + w, high, z + at], [x - w, high, z + at], [x - w, low, z + at], [x + w, low, z + at]].into_iter(), c, out);
                }
            }
            Shape::Polyhedron { vertices, faces } => {
                for (i, p) in vertices.iter().enumerate() {
                    if let Some(p) = p {
                        block(*p, if i == 0 { colour(2, CUBOID_POINT_1) } else { colour(1, POLY_POINT) }, out);
                    }
                }
                for face in faces {
                    let corners: Option<Vec<Point>> = face.iter().map(|&i| vertices.get(i).copied().flatten().map(|p| p.map(|v| v + 0.5))).collect();
                    if let Some(corners) = corners {
                        ring(corners.into_iter(), colour(0, POLY_BOX), out);
                    }
                }
            }
        }
    }
}

impl Selections {
    pub fn clear(&mut self) {
        *self = Self::default();
    }

    /// One message of the `worldedit:cui` channel, `type|argument|...`.
    pub fn message(&mut self, text: &str) {
        let (multi, text) = text.strip_prefix('+').map_or((false, text), |rest| (true, rest));
        let mut parts = text.split('|');
        let kind = parts.next().unwrap_or_default();
        let args: Vec<&str> = parts.collect();
        if kind == "s" {
            let region = args.first().and_then(|kind| Region::new(kind));
            if !multi {
                self.own = region;
                return;
            }
            match (args.get(1), region) {
                (Some(id), Some(region)) if self.multi.len() < 256 => {
                    self.multi.insert(id.to_string(), region);
                    self.active = Some(id.to_string());
                }
                (Some(id), None) => drop(self.multi.remove(*id)),
                (None, None) => self.multi.clear(),
                _ => {}
            }
            return;
        }
        let region = if multi { self.active.as_ref().and_then(|id| self.multi.get_mut(id)) } else { self.own.as_mut() };
        if let Some(region) = region {
            let _ = region.message(kind, &args);
        }
    }

    pub fn lines(&self, camera: Point) -> Vec<Line> {
        let mut out = Vec::new();
        for region in self.own.iter().chain(self.multi.values()) {
            region.lines(camera, &mut out);
        }
        out
    }

    pub fn is_empty(&self) -> bool {
        self.own.is_none() && self.multi.is_empty()
    }
}

fn line(from: Point, to: Point, colour: u32, out: &mut Vec<Line>) {
    out.push(Line { from, to, colour });
}

fn ring(points: impl Iterator<Item = Point>, colour: u32, out: &mut Vec<Line>) {
    let points: Vec<Point> = points.collect();
    for (i, &from) in points.iter().enumerate() {
        let to = points[(i + 1) % points.len()];
        if from != to {
            line(from, to, colour, out);
        }
    }
}

fn cube(a: Point, b: Point, colour: u32, out: &mut Vec<Line>) {
    for y in [a[1], b[1]] {
        ring([[a[0], y, a[2]], [b[0], y, a[2]], [b[0], y, b[2]], [a[0], y, b[2]]].into_iter(), colour, out);
    }
    for (x, z) in [(a[0], a[2]), (b[0], a[2]), (b[0], b[2]), (a[0], b[2])] {
        line([x, a[1], z], [x, b[1], z], colour, out);
    }
}

fn block(p: Point, colour: u32, out: &mut Vec<Line>) {
    cube(p.map(|v| v - PADDING), p.map(|v| v + 1.0 + PADDING), colour, out);
}

/// The bands around a cuboid, one a block, as far as 128 blocks from the camera.
fn grid(a: Point, b: Point, spacing: f64, camera: Point, colour: u32, out: &mut Vec<Line>) {
    if !(spacing >= 1.0) {
        return;
    }
    let range = CULL_RANGE * spacing;
    for axis in 0..3 {
        let (u, v) = ((axis + 1) % 3, (axis + 2) % 3);
        let first = ((camera[axis] - range - a[axis]) / spacing).ceil().max(0.0);
        let end = b[axis].min(camera[axis] + range);
        let mut at = a[axis] + first * spacing;
        while at <= end {
            // The box itself draws the last band.
            if b[axis] - at >= SKIP_THRESHOLD {
                let corner = |x: f64, y: f64| {
                    let mut p = [0.0; 3];
                    (p[axis], p[u], p[v]) = (at, x, y);
                    p
                };
                ring([corner(a[u], a[v]), corner(b[u], a[v]), corner(b[u], b[v]), corner(a[u], b[v])].into_iter(), colour, out);
            }
            at += spacing;
        }
    }
}

/// The colours of a line in front of and behind blocks, ARGB.
pub fn shades(rgba: u32) -> (u32, u32) {
    let [r, g, b, a] = rgba.to_be_bytes();
    let dim = |v: u8, share: f32| (f32::from(v) * share).round() as u8;
    (u32::from_be_bytes([a, r, g, b]), u32::from_be_bytes([dim(a, 0.25), dim(r, 0.75), dim(g, 0.75), dim(b, 0.75)]))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn told(messages: &[&str]) -> Selections {
        let mut s = Selections::default();
        for m in messages {
            s.message(m);
        }
        s
    }

    fn bounds(lines: &[Line]) -> [[i64; 3]; 2] {
        let all = || lines.iter().flat_map(|l| [l.from, l.to]);
        [f64::min as fn(f64, f64) -> f64, f64::max].map(|f| std::array::from_fn(|i| all().map(|p| p[i]).reduce(f).unwrap().round() as i64))
    }

    #[test]
    fn a_cuboid_has_its_box_grid_and_two_points() {
        let s = told(&["s|cuboid", "p|0|10|64|10|-1"]);
        assert_eq!(s.lines([0.0; 3]).len(), 12);
        let s = told(&["s|cuboid", "p|0|10|64|10|-1", "p|1|12|65|7|24"]);
        let lines = s.lines([10.0, 64.0, 10.0]);
        // 3 x 2 x 4 blocks: that many bands of four lines, the box and two blocks of twelve.
        assert_eq!(lines.len(), (3 + 2 + 4) * 4 + 12 * 3);
        assert_eq!(bounds(&lines), [[10, 64, 7], [13, 66, 11]]);
    }

    #[test]
    fn big_cuboids_are_drawn_near_the_camera_only() {
        let s = told(&["s|cuboid", "p|0|-5000|0|-5000|1", "p|1|5000|10|5000|1"]);
        assert!(s.lines([0.0, 64.0, 0.0]).len() < 2200);
    }

    #[test]
    fn other_shapes() {
        let s = told(&["s|cylinder", "cyl|0|64|0|3.5|3.5", "mm|60|64"]);
        assert_eq!(bounds(&s.lines([0.0; 3])), [[-3, 60, -3], [4, 65, 4]]);
        let s = told(&["s|ellipsoid", "e|0|0|64|0", "e|1|5.25|3.25|5.25"]);
        assert_eq!(bounds(&s.lines([0.0; 3])), [[-5, 61, -5], [6, 68, 6]]);
        let s = told(&["s|polygon2d", "p2|0|0|0|-1", "p2|1|10|0|-1", "p2|2|10|8|-1", "mm|60|62"]);
        assert_eq!(bounds(&s.lines([0.0; 3])), [[0, 60, 0], [11, 63, 9]]);
        let s = told(&["s|polyhedron", "p|0|0|0|0|0", "p|1|4|0|0|0", "p|2|0|4|0|0", "poly|0|1|2"]);
        assert_eq!(s.lines([0.0; 3]).len(), 3 * 12 + 3);
    }

    #[test]
    fn bad_messages_change_nothing() {
        let mut s = told(&["s|cuboid", "p|0|1|2|3|1"]);
        for bad in ["p|7|1|1|1|1", "p|0|x|1|1|1", "p|0|NaN|1|1|1", "cyl|1", "", "|||", "poly|1", "mm", "p|-1|0|0|0|0"] {
            s.message(bad);
        }
        assert_eq!(s.lines([0.0; 3]).len(), 12);
        s.message("s|unknown");
        assert!(s.is_empty());
    }

    #[test]
    fn regions_of_the_server_are_kept_by_name() {
        let mut s = told(&["+s|cuboid|a", "+p|0|0|0|0|1", "+s|cuboid|b", "+p|0|5|0|0|1"]);
        assert_eq!(s.lines([0.0; 3]).len(), 24);
        s.message("+s|clear|a");
        assert_eq!(s.lines([0.0; 3]).len(), 12);
        s.message("+s|clear");
        assert!(s.is_empty());
    }

    #[test]
    fn hidden_lines_are_darker_and_fainter() {
        assert_eq!(shades(0xCC33_33CC), (0xCCCC_3333, 0x3399_2626));
    }
}
