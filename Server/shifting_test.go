package main

import (
	"encoding/json"
	"net/http"
	"strconv"
	"testing"
)

func sampleShiftingCalibration() shiftingCalibration {
	number := func(n int) *int { return &n }
	c := shiftingCalibration{
		ID: "2F440880-C7A1-4695-B750-AC60D5FB15C1", Version: 1, AppVersion: "0.1.2",
		Drivetrain: shiftingDrivetrain{"KICKR CORE", "Zwift Cog v2", 42, 14},
		Parameters: make(map[string]*float64),
		Trials: []shiftingTrial{{
			ID: 1, FromGear: 7, ToGear: 8, TestGrade: number(0), FromLoad: number(-130), ToLoad: number(-90),
			Before: &shiftingMeasurement{180, 90}, After: &shiftingMeasurement{183, 89}, AckMS: number(300), Feel: "good",
		}},
	}
	for key, bounds := range shiftingRanges {
		value := bounds[0]
		c.Parameters[key] = &value
	}
	for gear := 2; gear <= 24; gear++ {
		value := 0.0
		c.Parameters["gear"+strconv.Itoa(gear)] = &value
	}
	return c
}

func TestShiftingCalibrationPersistenceAndRetry(t *testing.T) {
	f := local(t)
	const path = "/v1/shifting-calibrations"
	calibration := sampleShiftingCalibration()
	f.api(t, path, calibration, "", http.StatusOK, nil)
	f.api(t, path, calibration, "", http.StatusOK, nil)
	changed := calibration
	changed.Drivetrain.Cog = "Different cog"
	f.api(t, path, changed, "", http.StatusConflict, nil)
	var total int
	if err := f.app.db.QueryRow("SELECT count(*) FROM shifting_calibrations").Scan(&total); err != nil || total != 1 {
		t.Fatalf("want one stored calibration after retries, got %d: %v", total, err)
	}
	var raw []byte
	if err := f.app.db.QueryRow("SELECT payload FROM shifting_calibrations WHERE lower(trainer)=lower($1) AND cog_teeth=14",
		"kickr core").Scan(&raw); err != nil {
		t.Fatal(err)
	}
	var stored shiftingCalibration
	if err := json.Unmarshal(raw, &stored); err != nil || stored.Trials[0].Feel != "good" {
		t.Fatalf("invalid stored calibration: %v", err)
	}
}

func TestShiftingCalibrationRejectsIncompatibleOrIdentifyingFields(t *testing.T) {
	f := local(t)
	const path = "/v1/shifting-calibrations"
	badGear := sampleShiftingCalibration()
	badGear.Trials[0].ToGear = 10
	f.api(t, path, badGear, "", http.StatusBadRequest, nil)
	missing := sampleShiftingCalibration()
	missing.Parameters["base"] = nil
	f.api(t, path, missing, "", http.StatusBadRequest, nil)
	withAccount := struct {
		shiftingCalibration
		Account string `json:"account"`
	}{sampleShiftingCalibration(), "private"}
	f.api(t, path, withAccount, "", http.StatusBadRequest, nil)
}
