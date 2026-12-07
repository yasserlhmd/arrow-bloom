class_name Training
extends RefCounted
## Three tiny hand-made boards that teach the game before level 1. Nothing is
## lost here: blocked taps bounce back for free, and a coach line explains.

const BOARDS := [
	{
		"name": "Training 1 of 3", "width": 3, "height": 3, "shape": "rect",
		"mask": ["###", "###", "###"],
		"arrows": [
			{"cells": [[1, 0]], "dir": "Up", "kind": "Normal"},
			{"cells": [[0, 1], [1, 1], [2, 1]], "dir": "Right", "kind": "Normal"},
			{"cells": [[1, 2]], "dir": "Down", "kind": "Normal"},
		],
		"coach": "Tap an arrow. It slides out the way it points.",
	},
	{
		"name": "Training 2 of 3", "width": 3, "height": 3, "shape": "rect",
		"mask": ["###", "###", "###"],
		"arrows": [
			{"cells": [[0, 1], [1, 1]], "dir": "Right", "kind": "Normal"},
			{"cells": [[2, 0], [2, 1], [2, 2]], "dir": "Down", "kind": "Normal"},
			{"cells": [[0, 2]], "dir": "Left", "kind": "Normal"},
		],
		"coach": "Something is in this arrow's way. Tap it and see what happens.",
	},
	{
		"name": "Training 3 of 3", "width": 4, "height": 4, "shape": "rect",
		"mask": ["####", "####", "####", "####"],
		"arrows": [
			{"cells": [[0, 0], [1, 0]], "dir": "Right", "kind": "Normal"},
			{"cells": [[2, 0], [2, 1]], "dir": "Down", "kind": "Normal"},
			{"cells": [[0, 1], [0, 2], [0, 3]], "dir": "Down", "kind": "Normal"},
			{"cells": [[1, 2], [2, 2], [3, 2]], "dir": "Right", "kind": "Normal"},
			{"cells": [[3, 0]], "dir": "Down", "kind": "Normal"},
			{"cells": [[3, 3], [2, 3], [1, 3]], "dir": "Left", "kind": "Normal"},
			{"cells": [[1, 1]], "dir": "Up", "kind": "Normal"},
		],
		"coach": "Your turn. Find the right order. Stuck? Tap Hint, it's free here.",
	},
]


static func count() -> int:
	return BOARDS.size()


static func board(i: int) -> Dictionary:
	return BOARDS[clampi(i, 0, BOARDS.size() - 1)].duplicate(true)
