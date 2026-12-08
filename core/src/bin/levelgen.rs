//! levelgen: build the level pack, or print one level as ASCII.
//!
//!   levelgen pack <count> <out.json>
//!   levelgen show <n> [version]      (n > 300 uses the endless rules)
//!   levelgen json <n> [version]      the level as JSON (same as the game gets)
//!   levelgen endless <from> <to> [version]   one line per endless level

use arrow_core::{endless, pack, Dir, Kind};

fn main() {
    let args: Vec<String> = std::env::args().collect();
    match args.get(1).map(|s| s.as_str()) {
        Some("pack") => {
            let count: u32 = args.get(2).and_then(|s| s.parse().ok()).unwrap_or(100);
            let out = args.get(3).cloned().unwrap_or_else(|| "levels.json".into());
            let levels = pack::make_pack(count);
            for l in &levels {
                eprintln!(
                    "{:>3} {:<24} {:>2}x{:<2} arrows {:>3} depth {:>2} free {:>3} bot hearts {:.2} fail {:>3.0}% diff {:>5.1} (target {:>5.1})",
                    l.id, l.name, l.width, l.height, l.stats.arrows, l.stats.depth,
                    l.stats.initial_free, l.stats.bot_hearts, l.stats.bot_fail * 100.0, l.difficulty, pack::target(l.id)
                );
            }
            std::fs::write(&out, serde_json::to_string(&levels).unwrap()).unwrap();
            eprintln!("wrote {} levels to {out}", levels.len());
        }
        Some("shapes") => {
            let out = args.get(2).cloned().unwrap_or_else(|| "shapes.json".into());
            let v: Vec<_> = arrow_core::shapes::SHAPES
                .iter()
                .map(|s| serde_json::json!({"name": s.name, "title": s.title, "rows": s.rows}))
                .collect();
            std::fs::write(&out, serde_json::to_string(&v).unwrap()).unwrap();
            eprintln!("wrote {} shapes to {out}", v.len());
        }
        Some("endless") => {
            let from: u32 = args.get(2).and_then(|s| s.parse().ok()).unwrap_or(301).max(301);
            let to: u32 = args.get(3).and_then(|s| s.parse().ok()).unwrap_or(from + 99);
            let v: u32 = args.get(4).and_then(|s| s.parse().ok()).unwrap_or(endless::ENGINE_VERSION);
            for n in from..=to {
                let t = std::time::Instant::now();
                let (l, tried, passed) = endless::build(n, v);
                let p = endless::plan(n, v);
                let free = l.stats.initial_free as f32 / l.stats.arrows.max(1) as f32;
                println!(
                    "{:>5} {:<30} {:>2}x{:<2} {:<8} {:<10} {:<10} {:?} arrows {:>3} free {:>3.0}% depth {:>2} longest {:>2} bot {:>3.0}% diff {:>5.1} {:>4}ms {:>2}{} [{}]",
                    n, l.name, l.width, l.height, l.shape, p.recipe.tag(), format!("{:?}", p.beat), p.feature,
                    l.stats.arrows, free * 100.0, l.stats.depth,
                    l.arrows.iter().map(|a| a.cells.len()).max().unwrap_or(0),
                    l.stats.bot_fail * 100.0, l.difficulty, t.elapsed().as_millis(), tried, if passed { " " } else { "!" }, l.tags.join(",")
                );
            }
        }
        Some("json") => {
            let n: u32 = args.get(2).and_then(|s| s.parse().ok()).unwrap_or(1);
            let v: u32 = args.get(3).and_then(|s| s.parse().ok()).unwrap_or(endless::ENGINE_VERSION);
            println!("{}", serde_json::to_string(&endless::level(n, v)).unwrap());
        }
        Some("show") => {
            let n: u32 = args.get(2).and_then(|s| s.parse().ok()).unwrap_or(1);
            let v: u32 = args.get(3).and_then(|s| s.parse().ok()).unwrap_or(endless::ENGINE_VERSION);
            let l = endless::level(n, v);
            let mut grid = vec![vec!['.'; l.width as usize]; l.height as usize];
            for a in &l.arrows {
                for c in &a.cells {
                    grid[c[1] as usize][c[0] as usize] = match a.kind {
                        Kind::Chain => '*',
                        Kind::Coin => '$',
                        Kind::Normal => 'o',
                    };
                }
                let h = a.head();
                grid[h[1] as usize][h[0] as usize] = match a.dir {
                    Dir::Up => '^',
                    Dir::Right => '>',
                    Dir::Down => 'v',
                    Dir::Left => '<',
                };
            }
            println!("{} ({}x{}) difficulty {:.1}", l.name, l.width, l.height, l.difficulty);
            for row in grid {
                println!("{}", row.iter().collect::<String>());
            }
        }
        _ => eprintln!("usage: levelgen pack <count> <out.json> | levelgen show <n> [v] | levelgen endless <from> <to> [v]"),
    }
}
