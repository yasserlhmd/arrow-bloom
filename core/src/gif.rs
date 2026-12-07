//! Small animated GIF encoder for gameplay clips.
//!
//! Frames arrive as RGBA bytes. Each frame stores only the rectangle that
//! changed since the last one (unchanged pixels inside it are transparent),
//! with its own colour table. Arrow Bloom's art is mostly flat colours, so a
//! board clip stays small and keeps exact colours.

use std::collections::HashMap;

pub struct GifEncoder {
    w: usize,
    h: usize,
    out: Vec<u8>,
    prev: Vec<u8>,      // RGB of the previous source frame
    pending: Option<Frame>,
    carry: f32,         // fractional centiseconds not yet given to a frame
    frames: u32,
    table: Vec<u32>,    // LZW dictionary, (generation << 12 | code), indexed prefix*256+byte
    generation: u32,
}

struct Frame {
    x: usize,
    y: usize,
    w: usize,
    h: usize,
    palette: Vec<[u8; 3]>,
    transparent: Option<u8>,
    indices: Vec<u8>,
    delay: u32,
}

impl GifEncoder {
    pub fn new(width: usize, height: usize) -> Self {
        let w = width.clamp(1, 4096);
        let h = height.clamp(1, 4096);
        let mut out = Vec::with_capacity(1 << 20);
        out.extend_from_slice(b"GIF89a");
        out.extend_from_slice(&(w as u16).to_le_bytes());
        out.extend_from_slice(&(h as u16).to_le_bytes());
        out.extend_from_slice(&[0x00, 0, 0]); // no global colour table
        // Loop forever.
        out.extend_from_slice(&[0x21, 0xFF, 0x0B]);
        out.extend_from_slice(b"NETSCAPE2.0");
        out.extend_from_slice(&[0x03, 0x01, 0x00, 0x00, 0x00]);
        GifEncoder {
            w,
            h,
            out,
            prev: Vec::new(),
            pending: None,
            carry: 0.0,
            frames: 0,
            table: vec![0; 4096 * 256],
            generation: 1,
        }
    }

    pub fn frame_count(&self) -> u32 {
        self.frames
    }

    /// Adds one RGBA frame shown for `delay_cs` hundredths of a second
    /// (fractions carry over, so 15 fps averages out right).
    pub fn add_frame(&mut self, rgba: &[u8], delay_cs: f32) {
        let n = self.w * self.h;
        if rgba.len() < n * 4 {
            return;
        }
        self.carry += delay_cs.max(0.0);
        let delay = self.carry.floor() as u32;
        self.carry -= delay as f32;
        let rgb: Vec<u8> = rgba.chunks_exact(4).take(n).flat_map(|p| [p[0], p[1], p[2]]).collect();
        let first = self.prev.is_empty();
        // Bounding box of what changed.
        let (mut x0, mut y0, mut x1, mut y1) = (self.w, self.h, 0usize, 0usize);
        if first {
            (x0, y0, x1, y1) = (0, 0, self.w - 1, self.h - 1);
        } else {
            for y in 0..self.h {
                let row = y * self.w * 3;
                for x in 0..self.w {
                    let i = row + x * 3;
                    if rgb[i..i + 3] != self.prev[i..i + 3] {
                        x0 = x0.min(x);
                        x1 = x1.max(x);
                        y0 = y0.min(y);
                        y1 = y1.max(y);
                    }
                }
            }
        }
        if x0 > x1 {
            // Nothing moved: the last frame simply stays up longer.
            if let Some(p) = self.pending.as_mut() {
                p.delay += delay;
            }
            return;
        }
        let fw = x1 - x0 + 1;
        let fh = y1 - y0 + 1;
        // Collect the changed pixels and count colours.
        let mut changed = vec![true; fw * fh];
        let mut counts: HashMap<u32, u32> = HashMap::new();
        for y in 0..fh {
            for x in 0..fw {
                let i = ((y0 + y) * self.w + x0 + x) * 3;
                if !first && rgb[i..i + 3] == self.prev[i..i + 3] {
                    changed[y * fw + x] = false;
                    continue;
                }
                let c = (rgb[i] as u32) << 16 | (rgb[i + 1] as u32) << 8 | rgb[i + 2] as u32;
                *counts.entry(c).or_insert(0) += 1;
            }
        }
        let has_clear = changed.iter().any(|c| !c);
        let max_colours = if has_clear { 255 } else { 256 };
        let (palette, lookup) = build_palette(&counts, max_colours);
        let transparent = if has_clear { Some(palette.len() as u8) } else { None };
        let mut indices = Vec::with_capacity(fw * fh);
        let mut nearest: HashMap<u32, u8> = HashMap::new();
        for y in 0..fh {
            for x in 0..fw {
                if !changed[y * fw + x] {
                    indices.push(transparent.unwrap_or(0));
                    continue;
                }
                let i = ((y0 + y) * self.w + x0 + x) * 3;
                let c = (rgb[i] as u32) << 16 | (rgb[i + 1] as u32) << 8 | rgb[i + 2] as u32;
                let idx = match lookup.get(&c) {
                    Some(&k) => k,
                    None => *nearest.entry(c).or_insert_with(|| closest(&palette, c)),
                };
                indices.push(idx);
            }
        }
        self.flush();
        self.pending = Some(Frame { x: x0, y: y0, w: fw, h: fh, palette, transparent, indices, delay });
        self.prev = rgb;
        self.frames += 1;
    }

    /// Ends the file and returns its bytes.
    pub fn finish(mut self) -> Vec<u8> {
        self.flush();
        self.out.push(0x3B);
        self.out
    }

    fn flush(&mut self) {
        let Some(f) = self.pending.take() else { return };
        // Graphic control: delay, keep the frame (disposal 1), transparency.
        let packed = (1u8 << 2) | if f.transparent.is_some() { 1 } else { 0 };
        let delay = f.delay.clamp(2, 65535) as u16;
        self.out.extend_from_slice(&[0x21, 0xF9, 0x04, packed]);
        self.out.extend_from_slice(&delay.to_le_bytes());
        self.out.extend_from_slice(&[f.transparent.unwrap_or(0), 0x00]);
        // Image descriptor with a local colour table.
        let mut bits = 1;
        let colours = f.palette.len() + usize::from(f.transparent.is_some());
        while (1 << bits) < colours.max(2) {
            bits += 1;
        }
        self.out.push(0x2C);
        for v in [f.x, f.y, f.w, f.h] {
            self.out.extend_from_slice(&(v as u16).to_le_bytes());
        }
        self.out.push(0x80 | (bits - 1) as u8);
        for i in 0..(1usize << bits) {
            let c = f.palette.get(i).copied().unwrap_or([0, 0, 0]);
            self.out.extend_from_slice(&c);
        }
        let min_code = bits.max(2) as u8;
        self.out.push(min_code);
        let data = self.lzw(&f.indices, min_code);
        for chunk in data.chunks(255) {
            self.out.push(chunk.len() as u8);
            self.out.extend_from_slice(chunk);
        }
        self.out.push(0);
    }

    fn lzw(&mut self, indices: &[u8], min_code: u8) -> Vec<u8> {
        let clear = 1u32 << min_code;
        let eoi = clear + 1;
        let mut out = Vec::with_capacity(indices.len() / 2);
        let mut acc: u64 = 0;
        let mut nbits = 0u32;
        let mut size = min_code as u32 + 1;
        let mut next = eoi + 1;
        let emit = |code: u32, size: u32, out: &mut Vec<u8>, acc: &mut u64, nbits: &mut u32| {
            *acc |= (code as u64) << *nbits;
            *nbits += size;
            while *nbits >= 8 {
                out.push((*acc & 0xFF) as u8);
                *acc >>= 8;
                *nbits -= 8;
            }
        };
        self.new_generation();
        emit(clear, size, &mut out, &mut acc, &mut nbits);
        let mut iter = indices.iter();
        let Some(&first) = iter.next() else {
            emit(eoi, size, &mut out, &mut acc, &mut nbits);
            if nbits > 0 {
                out.push(acc as u8);
            }
            return out;
        };
        let mut prefix = first as u32;
        let mut tag = self.generation << 12;
        for &k in iter {
            let slot = (prefix as usize) * 256 + k as usize;
            let e = self.table[slot];
            if e >> 12 == tag >> 12 {
                prefix = e & 0xFFF;
                continue;
            }
            emit(prefix, size, &mut out, &mut acc, &mut nbits);
            if next < 4096 {
                self.table[slot] = tag | next;
                if next == (1 << size) && size < 12 {
                    size += 1;
                }
                next += 1;
            } else {
                emit(clear, size, &mut out, &mut acc, &mut nbits);
                self.new_generation();
                tag = self.generation << 12;
                size = min_code as u32 + 1;
                next = eoi + 1;
            }
            prefix = k as u32;
        }
        emit(prefix, size, &mut out, &mut acc, &mut nbits);
        // The decoder adds its entries one code later than we do, so it may
        // already read the end code one bit wider.
        if next == (1 << size) && size < 12 {
            size += 1;
        }
        emit(eoi, size, &mut out, &mut acc, &mut nbits);
        if nbits > 0 {
            out.push((acc & 0xFF) as u8);
        }
        out
    }

    fn new_generation(&mut self) {
        self.generation += 1;
        if self.generation >= (1 << 20) {
            self.table.iter_mut().for_each(|v| *v = 0);
            self.generation = 1;
        }
    }
}

/// Exact colours when they fit, otherwise the most used 15-bit colour bins
/// (each averaged) and a nearest-colour map for the rest.
fn build_palette(counts: &HashMap<u32, u32>, max: usize) -> (Vec<[u8; 3]>, HashMap<u32, u8>) {
    let mut lookup = HashMap::new();
    if counts.len() <= max {
        let mut palette = Vec::with_capacity(counts.len());
        let mut keys: Vec<u32> = counts.keys().copied().collect();
        keys.sort_unstable();
        for c in keys {
            lookup.insert(c, palette.len() as u8);
            palette.push([(c >> 16) as u8, (c >> 8) as u8, c as u8]);
        }
        if palette.is_empty() {
            palette.push([0, 0, 0]);
        }
        return (palette, lookup);
    }
    // bin -> (weight, r, g, b sums)
    let mut bins: HashMap<u32, (u64, u64, u64, u64)> = HashMap::new();
    for (&c, &n) in counts {
        let (r, g, b) = ((c >> 16) & 255, (c >> 8) & 255, c & 255);
        let key = (r >> 3) << 10 | (g >> 3) << 5 | (b >> 3);
        let e = bins.entry(key).or_insert((0, 0, 0, 0));
        e.0 += n as u64;
        e.1 += (r * n) as u64;
        e.2 += (g * n) as u64;
        e.3 += (b * n) as u64;
    }
    let mut v: Vec<_> = bins.into_iter().collect();
    v.sort_unstable_by(|a, b| b.1 .0.cmp(&a.1 .0).then(a.0.cmp(&b.0)));
    let palette: Vec<[u8; 3]> = v
        .iter()
        .take(max)
        .map(|(_, (n, r, g, b))| [(r / n) as u8, (g / n) as u8, (b / n) as u8])
        .collect();
    (palette, lookup)
}

fn closest(palette: &[[u8; 3]], c: u32) -> u8 {
    let (r, g, b) = (((c >> 16) & 255) as i32, ((c >> 8) & 255) as i32, (c & 255) as i32);
    let mut best = 0;
    let mut best_d = i32::MAX;
    for (i, p) in palette.iter().enumerate() {
        let dr = p[0] as i32 - r;
        let dg = p[1] as i32 - g;
        let db = p[2] as i32 - b;
        let d = 3 * dr * dr + 4 * dg * dg + 2 * db * db;
        if d < best_d {
            best_d = d;
            best = i;
        }
    }
    best as u8
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Minimal GIF decoder for the tests: returns the composited RGB frames.
    fn decode(data: &[u8]) -> (usize, usize, Vec<Vec<u8>>) {
        assert_eq!(&data[0..6], b"GIF89a");
        let w = u16::from_le_bytes([data[6], data[7]]) as usize;
        let h = u16::from_le_bytes([data[8], data[9]]) as usize;
        let mut p = 13;
        let mut canvas = vec![0u8; w * h * 3];
        let mut frames = Vec::new();
        let mut transparent: Option<u8> = None;
        loop {
            match data[p] {
                0x3B => break,
                0x21 => {
                    let label = data[p + 1];
                    p += 2;
                    if label == 0xF9 {
                        transparent = if data[p + 1] & 1 == 1 { Some(data[p + 4]) } else { None };
                    }
                    while data[p] != 0 {
                        p += data[p] as usize + 1;
                    }
                    p += 1;
                }
                0x2C => {
                    let rd = |i: usize| u16::from_le_bytes([data[i], data[i + 1]]) as usize;
                    let (fx, fy, fw, fh) = (rd(p + 1), rd(p + 3), rd(p + 5), rd(p + 7));
                    let packed = data[p + 9];
                    p += 10;
                    let n = 1usize << ((packed & 7) + 1);
                    let pal = data[p..p + n * 3].to_vec();
                    p += n * 3;
                    let min_code = data[p] as u32;
                    p += 1;
                    let mut bytes = Vec::new();
                    while data[p] != 0 {
                        let len = data[p] as usize;
                        bytes.extend_from_slice(&data[p + 1..p + 1 + len]);
                        p += len + 1;
                    }
                    p += 1;
                    let idx = lzw_decode(&bytes, min_code);
                    assert!(idx.len() >= fw * fh, "short frame {} < {}", idx.len(), fw * fh);
                    for y in 0..fh {
                        for x in 0..fw {
                            let k = idx[y * fw + x];
                            if Some(k) == transparent {
                                continue;
                            }
                            let o = ((fy + y) * w + fx + x) * 3;
                            canvas[o..o + 3].copy_from_slice(&pal[k as usize * 3..k as usize * 3 + 3]);
                        }
                    }
                    frames.push(canvas.clone());
                }
                b => panic!("bad block {b:#x} at {p}"),
            }
        }
        (w, h, frames)
    }

    fn lzw_decode(bytes: &[u8], min_code: u32) -> Vec<u8> {
        let clear = 1u32 << min_code;
        let eoi = clear + 1;
        let mut size = min_code + 1;
        let mut dict: Vec<Vec<u8>> = Vec::new();
        let reset = |dict: &mut Vec<Vec<u8>>| {
            dict.clear();
            for i in 0..clear {
                dict.push(vec![i as u8]);
            }
            dict.push(vec![]);
            dict.push(vec![]);
        };
        reset(&mut dict);
        let mut out = Vec::new();
        let mut prev: Option<Vec<u8>> = None;
        let (mut acc, mut nbits, mut pos) = (0u64, 0u32, 0usize);
        loop {
            while nbits < size {
                if pos >= bytes.len() {
                    return out;
                }
                acc |= (bytes[pos] as u64) << nbits;
                pos += 1;
                nbits += 8;
            }
            let code = (acc & ((1 << size) - 1)) as u32;
            acc >>= size;
            nbits -= size;
            if code == clear {
                reset(&mut dict);
                size = min_code + 1;
                prev = None;
                continue;
            }
            if code == eoi {
                return out;
            }
            let entry = if (code as usize) < dict.len() {
                dict[code as usize].clone()
            } else {
                let mut e = prev.clone().unwrap();
                e.push(e[0]);
                e
            };
            out.extend_from_slice(&entry);
            if let Some(pv) = prev {
                let mut ne = pv.clone();
                ne.push(entry[0]);
                dict.push(ne);
                if dict.len() == (1 << size) && size < 12 {
                    size += 1;
                }
            }
            prev = Some(entry);
        }
    }

    fn frame(w: usize, h: usize, f: impl Fn(usize, usize) -> [u8; 3]) -> Vec<u8> {
        let mut v = Vec::with_capacity(w * h * 4);
        for y in 0..h {
            for x in 0..w {
                let c = f(x, y);
                v.extend_from_slice(&[c[0], c[1], c[2], 255]);
            }
        }
        v
    }

    #[test]
    fn round_trips_flat_frames_exactly() {
        let (w, h) = (64, 40);
        let mut enc = GifEncoder::new(w, h);
        let mut want = Vec::new();
        for t in 0..6 {
            let f = frame(w, h, |x, y| if (x + t * 5) % 16 < 8 && y > 5 { [255, 122, 61] } else { [245, 241, 234] });
            want.push(f.chunks(4).flat_map(|p| [p[0], p[1], p[2]]).collect::<Vec<u8>>());
            enc.add_frame(&f, 6.67);
        }
        // A repeated frame only lengthens the previous one.
        enc.add_frame(&frame(w, h, |x, y| if (x + 25) % 16 < 8 && y > 5 { [255, 122, 61] } else { [245, 241, 234] }), 6.67);
        assert_eq!(enc.frame_count(), 6);
        let gif = enc.finish();
        let (dw, dh, frames) = decode(&gif);
        assert_eq!((dw, dh), (w, h));
        assert_eq!(frames.len(), 6);
        assert_eq!(frames, want);
    }

    #[test]
    fn many_colours_and_big_frames_decode() {
        let (w, h) = (200, 150);
        let mut enc = GifEncoder::new(w, h);
        for t in 0..3 {
            enc.add_frame(&frame(w, h, |x, y| [(x * 7 + t) as u8, (y * 3) as u8, ((x ^ y) * 5) as u8]), 10.0);
        }
        let (_, _, frames) = decode(&enc.finish());
        assert_eq!(frames.len(), 3);
        // Quantised, but close to the source.
        let src = frame(w, h, |x, y| [(x * 7 + 2) as u8, (y * 3) as u8, ((x ^ y) * 5) as u8]);
        let mut err = 0u64;
        for i in 0..w * h {
            for k in 0..3 {
                err += (src[i * 4 + k] as i32 - frames[2][i * 3 + k] as i32).unsigned_abs() as u64;
            }
        }
        assert!(err / (w * h * 3) as u64 <= 24, "mean error {}", err / (w * h * 3) as u64);
    }
}
