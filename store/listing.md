# Arrow Bloom: Google Play listing (v0.11.27)

Character limits in brackets. Privacy policy URL:
https://yasserlhmd.github.io/arrow-bloom/privacy.html
Data safety, content rating and target audience answers: store/data-safety.md

## App name (30)
Arrow Bloom: Arrow Puzzle

## Short description (80)
Tap arrows off the board and watch it bloom. 300 levels, daily races, no timer.

## Full description (4000)
Every arrow points somewhere. Tap one and it slides off the board, as long as
nothing is in its way. Pick the wrong one and it bounces back and costs a heart.
Clear every arrow and the board blooms into a picture.

EASY TO LEARN, HARD TO PUT DOWN
- Tap an arrow, watch it fly. That's the whole rule.
- 300 hand-tuned levels in 15 albums, with Hard and Super hard boards along
  the way and calm breather levels after them.
- Every board can be solved. Each one is built backwards from a solution.
- Special arrows: chain arrows, two-way arrows, and locked arrows that wait
  for their key.
- Picture boards shaped like a heart, a cat, a rocket and more.

SOMETHING NEW EVERY DAY
- A daily puzzle, a play streak and a growing daily gift.
- Bloom Rush: clear 7 new levels in a row and share the coin pot.
- Weekly league from Bronze to Diamond, and weekly events with stamp cards,
  picture pieces and sprint races. (Rivals are computer players until online
  leagues open, and the game says so.)
- A sticker book you fill only by playing. Stickers are never sold.
- A bloom garden that grows while you're away.

MORE WAYS TO PLAY
- Zen mode with no hearts and no timer, Time attack and Puzzle rush.
- Free run: pick the board size and rules, or play forever.
- Make your own boards in the editor and share them.
- Race friends live, or send a 6-digit challenge.
- Academy: short lessons that teach you to spot spirals, bottlenecks
  and decoys.

MADE FOR EVERYONE
- English and Arabic, with full right-to-left layout.
- Light, dark and high-contrast themes, colour-blind safe colours and larger
  arrows.
- Fits phones, foldables, tablets and TVs.
- Plays offline.

Hints, Magnet, X-ray and Slide help when you get stuck. Coins come from
playing; you can also buy them, but nothing in races or leagues can be bought.

## Category and tags
Category: Puzzle. Tags: logic, brain, relaxing, offline.

## Contact details (Play Console)
Email: (Yaser's support address). Website: https://yasserlhmd.github.io/arrow-bloom/

---

# العربية (Arabic listing)

## اسم التطبيق (30)
Arrow Bloom: لغز الأسهم

## وصف قصير (80)
أزح الأسهم عن اللوحة وشاهدها تزهر. 300 مستوى وسباقات يومية وبلا مؤقت.

## الوصف الكامل
كل سهم يشير إلى اتجاه. المسه فينزلق خارج اللوحة ما دام طريقه خاليًا. وإن
اخترت السهم الخطأ ارتد وخسرت قلبًا. أزل كل الأسهم فتزهر اللوحة صورةً جميلة.

سهلة التعلم، صعبة التوقف
- المس السهم وشاهده يطير. هذه هي القاعدة كلها.
- 300 مستوى في 15 ألبومًا، فيها مستويات صعبة وصعبة جدًا، تليها مستويات هادئة للراحة.
- كل لوحة قابلة للحل، فكل واحدة مبنية بالعكس من حلّها.
- أسهم خاصة: أسهم السلسلة، والأسهم ذات الاتجاهين، والأسهم المقفلة التي تنتظر مفتاحها.
- لوحات على شكل قلب وقطة وصاروخ وغيرها.

جديد كل يوم
- لغز يومي، وسلسلة أيام لعب، وهدية يومية تكبر.
- سباق الزهرة: اجتز 7 مستويات جديدة متتالية وتقاسم جائزة العملات.
- دوري أسبوعي من البرونزي إلى الماسي، وفعاليات أسبوعية. (المنافسون يلعبهم الكمبيوتر حتى يُفتح اللعب عبر الإنترنت، واللعبة تقول ذلك بوضوح.)
- دفتر ملصقات لا يُملأ إلا باللعب، ولا تُباع الملصقات أبدًا.
- حديقة زهور تنمو وأنت غائب.

طرق أخرى للعب
- نمط الهدوء بلا قلوب ولا مؤقت، وسباق الوقت، واندفاع الألغاز.
- اللعب الحر: اختر حجم اللوحة وقواعدها، أو العب بلا نهاية.
- صمّم لوحاتك وشاركها.
- تسابق مع أصدقائك مباشرةً، أو أرسل تحديًا من 6 أرقام.
- الأكاديمية: دروس قصيرة تعلمك اكتشاف الحلزونات والاختناقات والأفخاخ.

للجميع
- بالعربية والإنجليزية، مع اتجاه كامل من اليمين إلى اليسار.
- سمات فاتحة وداكنة وعالية التباين، وألوان مناسبة لعمى الألوان، وأسهم أكبر.
- تناسب الهواتف والأجهزة القابلة للطي والأجهزة اللوحية والتلفاز.
- تعمل دون اتصال.

---

## Assets
- screenshots/ : phone screenshots 1080x1920 (rebuild for v0.11.27 with the
  commands below; the old set shows the v0.8 screens)
- feature-graphic.png : 1024x500
- icon-512.png : 512x512
- gameplay-30s.mp4 : 720x1280 clip, usable as the store video

Rebuild with the real game:
    xvfb-run godot --path game --resolution 1080x1920 -- --shots /tmp/shots
    python3 tools/store_assets.py /tmp/shots store path/to/nunito-800.ttf
    xvfb-run godot --path game --resolution 1080x1920 --write-movie /tmp/demo.avi --fixed-fps 30 -- --demo
