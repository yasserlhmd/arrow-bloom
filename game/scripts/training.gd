class_name Training
extends RefCounted
## Five small hand-made boards that teach the game before level 1 (the
## fourth teaches combos, the last one peek and zoom). Nothing is
## lost here: blocked taps bounce back for free, and a coach line explains.

const BOARDS := [
	{
		"name": "Training 1 of 5", "width": 3, "height": 3, "shape": "rect",
		"mask": ["###", "###", "###"],
		"arrows": [
			{"cells": [[1, 0]], "dir": "Up", "kind": "Normal"},
			{"cells": [[0, 1], [1, 1], [2, 1]], "dir": "Right", "kind": "Normal"},
			{"cells": [[1, 2]], "dir": "Down", "kind": "Normal"},
		],
		"coach": "Tap an arrow. It slides out the way it points.",
	},
	{
		"name": "Training 2 of 5", "width": 3, "height": 3, "shape": "rect",
		"mask": ["###", "###", "###"],
		"arrows": [
			{"cells": [[0, 1], [1, 1]], "dir": "Right", "kind": "Normal"},
			{"cells": [[2, 0], [2, 1], [2, 2]], "dir": "Down", "kind": "Normal"},
			{"cells": [[0, 2]], "dir": "Left", "kind": "Normal"},
		],
		"coach": "Something is in this arrow's way. Tap it and see what happens.",
	},
	{
		"name": "Training 3 of 5", "width": 4, "height": 4, "shape": "rect",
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
	{
		"name": "Training 4 of 5", "width": 5, "height": 6, "shape": "rect",
		"mask": ["#####", "#####", "#####", "#####", "#####", "#####"],
		"arrows": [
			{"cells": [[1, 0], [0, 0]], "dir": "Left", "kind": "Normal"},
			{"cells": [[3, 0], [4, 0]], "dir": "Right", "kind": "Normal"},
			{"cells": [[1, 1], [0, 1]], "dir": "Left", "kind": "Normal"},
			{"cells": [[3, 1], [4, 1]], "dir": "Right", "kind": "Normal"},
			{"cells": [[1, 2], [0, 2]], "dir": "Left", "kind": "Normal"},
			{"cells": [[3, 2], [4, 2]], "dir": "Right", "kind": "Normal"},
			{"cells": [[1, 3], [0, 3]], "dir": "Left", "kind": "Normal"},
			{"cells": [[3, 3], [4, 3]], "dir": "Right", "kind": "Normal"},
			{"cells": [[1, 4], [0, 4]], "dir": "Left", "kind": "Normal"},
			{"cells": [[3, 4], [4, 4]], "dir": "Right", "kind": "Normal"},
			{"cells": [[1, 5], [0, 5]], "dir": "Left", "kind": "Normal"},
			{"cells": [[3, 5], [4, 5]], "dir": "Right", "kind": "Normal"},
			{"cells": [[2, 0]], "dir": "Up", "kind": "Normal"},
			{"cells": [[2, 1]], "dir": "Up", "kind": "Normal"},
			{"cells": [[2, 2]], "dir": "Up", "kind": "Normal"},
			{"cells": [[2, 3]], "dir": "Down", "kind": "Normal"},
			{"cells": [[2, 4]], "dir": "Down", "kind": "Normal"},
			{"cells": [[2, 5]], "dir": "Down", "kind": "Normal"}
		],
		"coach": "Combo time! Clear arrows one after another, each within 1.5 seconds. Reach x5.",
		"combo": 5,
	},
	{
		"name": "Training 5 of 5", "width": 8, "height": 11, "shape": "rect",
		"mask": ["########", "########", "########", "########", "########", "########", "########", "########", "########", "########", "########"],
		"arrows": [
			{"cells": [[0, 2], [0, 1], [0, 0]], "dir": "Up", "kind": "Normal"},
			{"cells": [[0, 4], [0, 3]], "dir": "Up", "kind": "Normal"},
			{"cells": [[0, 6], [0, 7], [0, 8]], "dir": "Down", "kind": "Normal"},
			{"cells": [[0, 9], [0, 10]], "dir": "Down", "kind": "Normal"},
			{"cells": [[1, 2], [1, 1], [1, 0]], "dir": "Up", "kind": "Normal"},
			{"cells": [[1, 4], [1, 3]], "dir": "Up", "kind": "Normal"},
			{"cells": [[1, 6], [1, 7], [1, 8]], "dir": "Down", "kind": "Normal"},
			{"cells": [[1, 9], [1, 10]], "dir": "Down", "kind": "Normal"},
			{"cells": [[2, 4], [2, 3], [2, 2], [2, 1], [2, 0]], "dir": "Up", "kind": "Normal"},
			{"cells": [[2, 6], [2, 7], [2, 8]], "dir": "Down", "kind": "Normal"},
			{"cells": [[2, 9], [2, 10]], "dir": "Down", "kind": "Normal"},
			{"cells": [[3, 2], [3, 1], [3, 0]], "dir": "Up", "kind": "Normal"},
			{"cells": [[3, 4], [3, 3]], "dir": "Up", "kind": "Normal"},
			{"cells": [[3, 6], [3, 7], [3, 8]], "dir": "Down", "kind": "Normal"},
			{"cells": [[3, 9], [3, 10]], "dir": "Down", "kind": "Normal"},
			{"cells": [[4, 2], [4, 1], [4, 0]], "dir": "Up", "kind": "Normal"},
			{"cells": [[4, 4], [4, 3]], "dir": "Up", "kind": "Normal"},
			{"cells": [[4, 6], [4, 7], [4, 8]], "dir": "Down", "kind": "Normal"},
			{"cells": [[4, 9], [4, 10]], "dir": "Down", "kind": "Normal"},
			{"cells": [[5, 4], [5, 3], [5, 2], [5, 1], [5, 0]], "dir": "Up", "kind": "Normal"},
			{"cells": [[5, 6], [5, 7], [5, 8]], "dir": "Down", "kind": "Normal"},
			{"cells": [[5, 9], [5, 10]], "dir": "Down", "kind": "Normal"},
			{"cells": [[6, 2], [6, 1], [6, 0]], "dir": "Up", "kind": "Normal"},
			{"cells": [[6, 4], [6, 3]], "dir": "Up", "kind": "Normal"},
			{"cells": [[6, 6], [6, 7], [6, 8]], "dir": "Down", "kind": "Normal"},
			{"cells": [[6, 9], [6, 10]], "dir": "Down", "kind": "Normal"},
			{"cells": [[7, 2], [7, 1], [7, 0]], "dir": "Up", "kind": "Normal"},
			{"cells": [[7, 4], [7, 3]], "dir": "Up", "kind": "Normal"},
			{"cells": [[7, 6], [7, 7], [7, 8]], "dir": "Down", "kind": "Normal"},
			{"cells": [[7, 9], [7, 10]], "dir": "Down", "kind": "Normal"},
			{"cells": [[3, 5], [2, 5], [1, 5], [0, 5]], "dir": "Left", "kind": "Normal"},
			{"cells": [[4, 5], [5, 5], [6, 5], [7, 5]], "dir": "Right", "kind": "Normal"},
		],
		"coach": "Big boards: hold your finger on an arrow to see the line it will travel.",
		"gestures": true,
	},
]


static func count() -> int:
	return BOARDS.size()


static func board(i: int) -> Dictionary:
	return BOARDS[clampi(i, 0, BOARDS.size() - 1)].duplicate(true)
