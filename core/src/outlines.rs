//! Endless board outlines.
//!
//! Hand-drawn pictures run out; outlines don't. Each outline is built from a
//! seed by a family recipe (petal, blob, ring, cross, diamond, twin, steps,
//! arch) with random proportions, then cleaned up: no stray cells, no tiny
//! islands, cropped to its bounding box. Integer maths only, so every
//! platform draws the same outline from the same seed.

use crate::rng::Rng;

pub const FAMILIES: &[&str] = &["petal", "blob", "ring", "cross", "diamond", "twin", "steps", "arch"];

/// An outline of about `w` x `h` cells. Returns the mask rows.
pub fn outline(family: &str, seed: u64, w: usize, h: usize) -> Vec<String> {
    let mut rng = Rng::new(seed ^ 0x0071_17E5);
    let (w, h) = (w.max(6) as i64, h.max(6) as i64);
    let mut g = vec![false; (w * h) as usize];
    let set = |g: &mut Vec<bool>, x: i64, y: i64, v: bool| {
        if x >= 0 && y >= 0 && x < w && y < h {
            g[(y * w + x) as usize] = v;
        }
    };
    // Filled ellipse centred on (cx, cy) with radii (rx, ry), all in half
    // cells so odd sizes stay centred.
    let ellipse = |g: &mut Vec<bool>, cx2: i64, cy2: i64, rx2: i64, ry2: i64, v: bool| {
        let (rx2, ry2) = (rx2.max(1), ry2.max(1));
        for y in 0..h {
            for x in 0..w {
                let dx = 2 * x + 1 - cx2;
                let dy = 2 * y + 1 - cy2;
                if dx * dx * ry2 * ry2 + dy * dy * rx2 * rx2 <= rx2 * rx2 * ry2 * ry2 {
                    g[(y * w + x) as usize] = v;
                }
            }
        }
    };
    let r = |rng: &mut Rng, lo: i64, hi: i64| rng.range(lo.max(0) as usize, hi.max(lo).max(0) as usize) as i64;
    match family {
        // Four-fold symmetric flower: a core plus petals on both axes.
        "petal" => {
            let core = r(&mut rng, w * 4 / 10, w * 6 / 10);
            ellipse(&mut g, w, h, core, core * h / w, true);
            let petals = r(&mut rng, 1, 2);
            for _ in 0..petals {
                let off = r(&mut rng, w / 4, w / 3);
                let pr = r(&mut rng, w / 4, w * 2 / 5);
                let offy = off * h / w;
                for (sx, sy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    ellipse(&mut g, w + 2 * off * sx, h + 2 * offy * sy, pr, pr * h / w, true);
                }
            }
        }
        // Mirror-symmetric union of a few ellipses.
        "blob" => {
            let k = r(&mut rng, 3, 5);
            for _ in 0..k {
                let cx = r(&mut rng, w / 4, w / 2);
                let cy = r(&mut rng, h / 5, h * 4 / 5);
                let rx = r(&mut rng, w / 5, w * 2 / 5);
                let ry = r(&mut rng, h / 6, h * 2 / 5);
                ellipse(&mut g, 2 * cx, 2 * cy, 2 * rx, 2 * ry, true);
                ellipse(&mut g, 2 * (w - cx), 2 * cy, 2 * rx, 2 * ry, true);
            }
        }
        // Frame: round or square, with a hole in the middle.
        "ring" => {
            let round = rng.range(0, 1) == 1;
            let hx = r(&mut rng, w * 3 / 10, w * 4 / 10);
            let hy = r(&mut rng, h * 3 / 10, h * 4 / 10);
            if round {
                ellipse(&mut g, w, h, w, h, true);
                ellipse(&mut g, w, h, hx, hy, false);
            } else {
                for y in 0..h {
                    for x in 0..w {
                        let inside = (2 * x + 1 - w).abs() < hx && (2 * y + 1 - h).abs() < hy;
                        set(&mut g, x, y, !inside);
                    }
                }
            }
        }
        // Plus sign with arms of random thickness.
        "cross" => {
            let aw = r(&mut rng, w * 3 / 10, w / 2);
            let ah = r(&mut rng, h * 3 / 10, h / 2);
            for y in 0..h {
                for x in 0..w {
                    let v = (2 * x + 1 - w).abs() <= aw || (2 * y + 1 - h).abs() <= ah;
                    set(&mut g, x, y, v);
                }
            }
        }
        // Rhombus, optionally with its tips clipped.
        "diamond" => {
            let clip = r(&mut rng, 0, h / 6);
            for y in 0..h {
                for x in 0..w {
                    let dx = (2 * x + 1 - w).abs() * h;
                    let dy = (2 * y + 1 - h).abs() * w;
                    let v = dx + dy <= w * h + w * h / 5 && y >= clip && y < h - clip;
                    set(&mut g, x, y, v);
                }
            }
        }
        // Two islands joined by a bridge, stacked (phones are tall).
        "twin" => {
            let rx = r(&mut rng, w * 3 / 5, w * 4 / 5);
            let ry = r(&mut rng, h / 5, h * 3 / 10);
            ellipse(&mut g, w, h / 2 + 1, rx, ry * 2, true);
            ellipse(&mut g, w, 2 * h - h / 2 - 1, rx, ry * 2, true);
            let bw = r(&mut rng, 1, (w / 6).max(1));
            for y in h / 4..h - h / 4 {
                for x in (w / 2 - bw)..(w / 2 + bw + 1) {
                    set(&mut g, x, y, true);
                }
            }
        }
        // Diagonal staircase band.
        "steps" => {
            let n = r(&mut rng, 3, 5);
            let band = r(&mut rng, n + 1, n + 3);
            let flip = rng.range(0, 1) == 1;
            for y in 0..h {
                let step = y * n / h;
                for x in 0..w {
                    let sx = x * n / w;
                    let d = if flip { n - 1 - sx } else { sx };
                    set(&mut g, x, y, (d - step).abs() * band <= band + 1 + band / 2);
                }
            }
        }
        // Arch / gate: a rounded top with legs.
        "arch" => {
            let leg = r(&mut rng, w / 4, w * 2 / 5);
            let top = r(&mut rng, h * 2 / 5, h / 2);
            ellipse(&mut g, w, 2 * top, w, 2 * top, true);
            for y in top..h {
                for x in 0..w {
                    if x < leg || x >= w - leg {
                        set(&mut g, x, y, true);
                    }
                }
            }
            let inner = r(&mut rng, (w - 2 * leg) / 2, (w - 2 * leg) / 2 + 1);
            ellipse(&mut g, w, 2 * top + 2, 2 * inner, 2 * (top / 2).max(1), false);
            for y in top + 1..h {
                for x in leg..w - leg {
                    set(&mut g, x, y, false);
                }
            }
        }
        _ => g.iter_mut().for_each(|c| *c = true),
    }
    clean(&mut g, w, h);
    let rows = crop(&g, w, h);
    let count: usize = rows.iter().map(|r| r.chars().filter(|&c| c == '#').count()).sum();
    if count < 30 {
        // Degenerate draw (should not happen for sane sizes): a plain board.
        return crate::shapes::rect(w as usize, h as usize);
    }
    rows
}

/// Remove cells with fewer than two playable neighbours (repeat until stable),
/// then drop islands smaller than 12 cells.
fn clean(g: &mut [bool], w: i64, h: i64) {
    let at = |g: &[bool], x: i64, y: i64| x >= 0 && y >= 0 && x < w && y < h && g[(y * w + x) as usize];
    loop {
        let mut changed = false;
        for y in 0..h {
            for x in 0..w {
                if !at(g, x, y) {
                    continue;
                }
                let n = [(1, 0), (-1, 0), (0, 1), (0, -1)].iter().filter(|(dx, dy)| at(g, x + dx, y + dy)).count();
                if n < 2 {
                    g[(y * w + x) as usize] = false;
                    changed = true;
                }
            }
        }
        if !changed {
            break;
        }
    }
    let mut seen = vec![false; g.len()];
    for start in 0..g.len() {
        if !g[start] || seen[start] {
            continue;
        }
        let mut comp = vec![start];
        seen[start] = true;
        let mut i = 0;
        while i < comp.len() {
            let c = comp[i] as i64;
            i += 1;
            let (x, y) = (c % w, c / w);
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let (nx, ny) = (x + dx, y + dy);
                if at(g, nx, ny) && !seen[(ny * w + nx) as usize] {
                    seen[(ny * w + nx) as usize] = true;
                    comp.push((ny * w + nx) as usize);
                }
            }
        }
        if comp.len() < 12 {
            for c in comp {
                g[c] = false;
            }
        }
    }
}

fn crop(g: &[bool], w: i64, h: i64) -> Vec<String> {
    let (mut x0, mut y0, mut x1, mut y1) = (w, h, -1, -1);
    for y in 0..h {
        for x in 0..w {
            if g[(y * w + x) as usize] {
                x0 = x0.min(x);
                y0 = y0.min(y);
                x1 = x1.max(x);
                y1 = y1.max(y);
            }
        }
    }
    if x1 < 0 {
        return Vec::new();
    }
    (y0..=y1)
        .map(|y| (x0..=x1).map(|x| if g[(y * w + x) as usize] { '#' } else { '.' }).collect())
        .collect()
}

/// Draw a picture up to twice its size, as big as fits `max_w` x `max_h`
/// (nearest-cell resampling, integer maths).
pub fn fit(rows: &[&str], max_w: usize, max_h: usize) -> Vec<String> {
    let h = rows.len();
    let w = rows.iter().map(|r| r.len()).max().unwrap_or(1);
    if 2 * w <= max_w && 2 * h <= max_h {
        return crate::shapes::scale(rows, 2);
    }
    let k = (max_w * 1000 / w).min(max_h * 1000 / h).min(2000).max(1000);
    let (nw, nh) = (w * k / 1000, h * k / 1000);
    let grid: Vec<Vec<char>> = rows.iter().map(|r| r.chars().collect()).collect();
    (0..nh)
        .map(|y| {
            let sy = y * h / nh;
            (0..nw).map(|x| *grid[sy].get(x * w / nw).unwrap_or(&'.')).collect()
        })
        .collect()
}

/// Mirror a picture left to right (a fish that swims the other way).
pub fn mirror(rows: &[String]) -> Vec<String> {
    rows.iter().map(|r| r.chars().rev().collect()).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_family_draws_a_usable_outline() {
        for f in FAMILIES {
            for seed in 0..40u64 {
                for (w, h) in [(12, 16), (18, 24), (24, 34)] {
                    let rows = outline(f, seed, w, h);
                    let cells: usize = rows.iter().map(|r| r.chars().filter(|&c| c == '#').count()).sum();
                    assert!(cells >= 30, "{f} seed {seed} {w}x{h}: {cells} cells");
                    assert!(rows.len() <= h && rows[0].len() <= w, "{f} fits");
                    // Same seed, same outline.
                    assert_eq!(rows, outline(f, seed, w, h));
                }
            }
        }
    }

    #[test]
    fn seeds_give_different_outlines() {
        let mut seen = std::collections::HashSet::new();
        for seed in 0..30u64 {
            seen.insert(outline("blob", seed, 18, 24));
        }
        assert!(seen.len() >= 25, "only {} distinct blobs", seen.len());
    }
}
