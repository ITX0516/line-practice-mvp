extends Node
## Choices made in the main menu (autoload "Game"): the car, the track mode and the
## difficulty preset. Read by scripts/car_controller.gd when the driving scene starts.

var car_model: String = "ks_porsche_911_gt3_r_2016"
## "spa" = the AC install's Spa-Francorchamps, "oval" = the flat oval practice ground.
var track_mode: String = "spa"
## -1: keep the saved difficulty; 0 娱乐玩家, 1 中级车手, 2 职业难度.
var difficulty: int = -1
## Track visual quality: "lite" (精简版), "perf" (性能版: full geometry, lower-res textures),
## "full" (完整版: full geometry + original textures, imported separately).
var track_quality: String = "lite"
