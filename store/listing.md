# Arrow Bloom: store listing draft

Draft text for Google Play (limits in brackets). Check the facts again before
publishing, and add a privacy policy URL once real analytics or ads ship.

## App name (30)
Arrow Bloom: Arrow Puzzle

## Short description (80)
Tap arrows off the board and reveal a picture. 300 relaxing logic levels.

## Full description (4000)
Every arrow points somewhere. Tap one and it slides off the board, as long as
nothing is in its way. Pick the wrong one and it bounces back and costs a heart.
Clear every arrow and the board blooms into a picture.

WHY YOU'LL LIKE IT
- Simple to learn: tap an arrow, watch it fly.
- Every level can be solved. Each board is built backwards from a solution.
- 300 levels in 15 albums, from gentle warm-ups to long, winding boards.
- Picture boards shaped like a heart, a cat, a rocket and more. Collect all 15.
- Special arrows: chain arrows that clear their neighbours, two-way arrows,
  and locked arrows that wait for their key.
- A new daily puzzle every day. Keep your streak going.
- Challenge a friend with a 6-digit code: you both play the same board.
- Hints, Magnet and X-ray when you get stuck.
- Light, dark and high-contrast themes, plus colour themes to unlock.
- Plays offline. No timer, no rush.

Share your finished pictures with friends straight from the album.

## Category and tags
Category: Puzzle. Tags: logic, brain, relaxing, offline.

## Content rating notes
No violence, no user chat, no user-generated content. Ads and purchases are
not live yet; update the questionnaire when they are.

## Assets in this folder
- screenshots/ : five 1080x1920 phone screenshots with captions
- feature-graphic.png : 1024x500
- icon-512.png : 512x512
- gameplay-30s.mp4 : 720x1280 clip, usable as a store video or a test ad
- share-*.png : examples of the card players share

Rebuild everything with the real game:
    xvfb-run godot --path game --resolution 1080x1920 -- --shots /tmp/shots
    python3 tools/store_assets.py /tmp/shots store path/to/nunito-800.ttf
    xvfb-run godot --path game --resolution 1080x1920 --write-movie /tmp/demo.avi --fixed-fps 30 -- --demo
