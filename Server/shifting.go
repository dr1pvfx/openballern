package main

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"time"
	"unicode"
)

const shiftingCalibrationSchema = `
CREATE TABLE IF NOT EXISTS shifting_calibrations (
 id TEXT PRIMARY KEY, received_at INTEGER NOT NULL,
 trainer TEXT NOT NULL COLLATE NOCASE, cog TEXT NOT NULL COLLATE NOCASE,
 chainring_teeth INTEGER NOT NULL, cog_teeth INTEGER NOT NULL, payload BLOB NOT NULL
);
CREATE INDEX IF NOT EXISTS shifting_drivetrain
 ON shifting_calibrations(trainer,cog,chainring_teeth,cog_teeth,received_at);
`

var (
	shiftingID         = regexp.MustCompile(`(?i)^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$`)
	shiftingAppVersion = regexp.MustCompile(`^[0-9][0-9A-Za-z.+-]{0,31}$`)
	shiftingRanges     = map[string][2]float64{
		"base": {-2, 4}, "spread": {0, 7}, "progression": {1, 1.2}, "gain": {0.25, 1.5},
		"uphill": {0, 1}, "uphillProgression": {1, 1.08}, "downhill": {0, 0.6},
		"taper": {1, 12}, "relief": {0, 4}, "minimum": {-3.9, 0}, "maximum": {0, 14},
		"shiftStep": {0.05, 2}, "rampStep": {0.05, 0.5},
		"shiftInterval": {0.075, 1}, "rampInterval": {0.4, 1.5},
		"rolling": {0, 40}, "windDrag": {0, 20},
	}
)

type shiftingDrivetrain struct {
	Trainer        string `json:"trainer"`
	Cog            string `json:"cog"`
	ChainringTeeth int    `json:"chainringTeeth"`
	CogTeeth       int    `json:"cogTeeth"`
}

type shiftingMeasurement struct {
	Watts int `json:"watts"`
	RPM   int `json:"rpm"`
}

type shiftingTrial struct {
	ID        int                  `json:"id"`
	FromGear  int                  `json:"fromGear"`
	ToGear    int                  `json:"toGear"`
	TestGrade *int                 `json:"testGrade"`
	FromLoad  *int                 `json:"fromLoad"`
	ToLoad    *int                 `json:"toLoad"`
	Before    *shiftingMeasurement `json:"before"`
	After     *shiftingMeasurement `json:"after,omitempty"`
	AckMS     *int                 `json:"ackMS,omitempty"`
	Feel      string               `json:"feel"`
}

type shiftingCalibration struct {
	ID         string              `json:"id"`
	Version    int                 `json:"version"`
	AppVersion string              `json:"appVersion"`
	Drivetrain shiftingDrivetrain  `json:"drivetrain"`
	Parameters map[string]*float64 `json:"parameters"`
	Trials     []shiftingTrial     `json:"trials"`
}

func shiftingModel(s string) bool {
	if len(s) == 0 || len(s) > 80 {
		return false
	}
	for _, ch := range s {
		if !unicode.IsLetter(ch) && !unicode.IsNumber(ch) && !unicode.IsMark(ch) && !strings.ContainsRune(" ._()+/-", ch) {
			return false
		}
	}
	return true
}

func (m *shiftingMeasurement) valid() bool {
	return m != nil && m.Watts >= 0 && m.Watts <= 5000 && m.RPM >= 35 && m.RPM <= 255
}

func (t shiftingTrial) valid() bool {
	if t.ID < 1 || t.FromGear < 1 || t.FromGear > 24 || t.ToGear < 1 || t.ToGear > 24 ||
		(t.ToGear-t.FromGear != 1 && t.FromGear-t.ToGear != 1) ||
		t.TestGrade == nil || *t.TestGrade < -3 || *t.TestGrade > 8 ||
		t.FromLoad == nil || t.ToLoad == nil || *t.FromLoad < -400 || *t.FromLoad > 1400 ||
		*t.ToLoad < -400 || *t.ToLoad > 1400 || !t.Before.valid() || (t.After != nil && !t.After.valid()) {
		return false
	}
	if t.AckMS != nil && (*t.AckMS < 0 || *t.AckMS > 15000 || *t.FromLoad == *t.ToLoad) ||
		t.After != nil && t.AckMS == nil && *t.FromLoad != *t.ToLoad {
		return false
	}
	switch t.Feel {
	case "good", "tooHard", "tooSoft", "tooSlow", "tooAbrupt", "noChange", "reversed", "other":
		return true
	}
	return false
}

func (c *shiftingCalibration) valid() bool {
	d := &c.Drivetrain
	d.Trainer = strings.TrimSpace(d.Trainer)
	d.Cog = strings.TrimSpace(d.Cog)
	if c.Version != 1 || !shiftingID.MatchString(c.ID) || !shiftingAppVersion.MatchString(c.AppVersion) ||
		!shiftingModel(d.Trainer) || !shiftingModel(d.Cog) ||
		d.ChainringTeeth < 20 || d.ChainringTeeth > 80 || d.CogTeeth < 8 || d.CogTeeth > 60 ||
		len(c.Parameters) != len(shiftingRanges)+23 || len(c.Trials) == 0 || len(c.Trials) > 12 {
		return false
	}
	for key, bounds := range shiftingRanges {
		if val := c.Parameters[key]; val == nil || *val < bounds[0] || *val > bounds[1] {
			return false
		}
	}
	if *c.Parameters["shiftInterval"] > *c.Parameters["rampInterval"] {
		return false
	}
	for gear := 2; gear <= 24; gear++ {
		if val := c.Parameters["gear"+strconv.Itoa(gear)]; val == nil || *val < -4 || *val > 4 {
			return false
		}
	}
	last := 0
	for _, trial := range c.Trials {
		if !trial.valid() || trial.ID <= last {
			return false
		}
		last = trial.ID
	}
	c.ID = strings.ToLower(c.ID)
	return true
}

func (a *app) submitShiftingCalibration(w http.ResponseWriter, r *http.Request) {
	if !a.allow(w, "shifting:"+a.source(r), 4, 1.0/60) || !a.allow(w, "shifting-global", 40, 0.5) {
		return
	}
	var calibration shiftingCalibration
	body := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16*1024))
	body.DisallowUnknownFields()
	if body.Decode(&calibration) != nil || body.Decode(new(any)) != io.EOF || !calibration.valid() {
		fail(w, http.StatusBadRequest, "Invalid shifting calibration")
		return
	}
	payload, err := json.Marshal(calibration)
	if err != nil {
		unavailable(w)
		return
	}
	d := calibration.Drivetrain
	res, err := a.db.ExecContext(r.Context(), `INSERT INTO shifting_calibrations
		(id,received_at,trainer,cog,chainring_teeth,cog_teeth,payload) VALUES($1,$2,$3,$4,$5,$6,$7)
		ON CONFLICT(id) DO NOTHING`, calibration.ID, time.Now().Unix(), d.Trainer, d.Cog, d.ChainringTeeth, d.CogTeeth, payload)
	if err != nil {
		unavailable(w)
		return
	}
	count, err := res.RowsAffected()
	if err != nil {
		unavailable(w)
		return
	}
	if count == 0 {
		var stored []byte
		if err := a.db.QueryRowContext(r.Context(), "SELECT payload FROM shifting_calibrations WHERE id=$1", calibration.ID).Scan(&stored); err != nil {
			unavailable(w)
			return
		}
		if !bytes.Equal(stored, payload) {
			fail(w, http.StatusConflict, "Calibration identifier already used")
			return
		}
	}
	reply(w, http.StatusOK, map[string]bool{"ok": true})
}
