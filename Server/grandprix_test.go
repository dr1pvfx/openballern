package main

import "testing"

func TestGrandPrixLaps(t *testing.T) {
	if len(laps) != 186 {
		t.Fatalf("registered %d courses", len(laps))
	}
	for id, length := range map[string]float64{
		"gpmonza7": 5793, "gpmonza2": 10000, "gpsuzuka2": 5807, "gpmonaco6": 3337,
		"gpnordschleife": 20832, "gpnurburgring1": 22835,
		"gpspafrancorchamps1": 14100, "gpspafrancorchamps4": 7004,
	} {
		if laps[id] != length {
			t.Errorf("%s lap is %.0f m, want %.0f", id, laps[id], length)
		}
	}
}
