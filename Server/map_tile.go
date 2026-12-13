package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"math"
	"regexp"
	"strconv"
	"strings"
	"unicode"
	"unicode/utf8"
)

const maxMapBytes = 2 << 20

// One Web Mercator z14 tile. Re-encode validated fields before storage to
// avoid retaining unrelated metadata or forwarding ambiguous input to riders.
type mapTile struct {
	Version int         `json:"version"`
	Style   string      `json:"style"`
	X       *int        `json:"x"`
	Y       *int        `json:"y"`
	Credit  string      `json:"credit"`
	Heights []mapNumber `json:"heights"`
	Objects mapObjects  `json:"objects"`
	Photo   *string     `json:"photo,omitempty"`
}

type mapObject struct {
	Kind   string        `json:"kind"`
	Points [][]mapNumber `json:"points"`
	Height *float64      `json:"height,omitempty"`
	Color  *string       `json:"color,omitempty"`
}

type mapObjects []mapObject
type mapNumber float64

var mapColor = regexp.MustCompile(`^#[a-fA-F0-9]{6}$`)
var invalidGeometry = errors.New("invalid map geometry")

// JSON null would silently decode to a valid zero in a []float64.
func (v *mapNumber) UnmarshalJSON(data []byte) error {
	f, err := strconv.ParseFloat(string(data), 64)
	*v = mapNumber(f)
	return err
}

func (objects *mapObjects) UnmarshalJSON(data []byte) error {
	d := json.NewDecoder(bytes.NewReader(data))
	d.DisallowUnknownFields()
	if start, err := d.Token(); err != nil || start != json.Delim('[') {
		return invalidGeometry
	}
	// Check budgets while decoding. A string of empty objects should never
	// allocate an entire 2 MiB request's worth of expanded structs.
	*objects = mapObjects{}
	remaining := 32000
	for d.More() {
		var item mapObject
		if len(*objects) >= 4000 || d.Decode(&item) != nil || !item.valid() {
			return invalidGeometry
		}
		remaining -= len(item.Points)
		if remaining < 0 {
			return invalidGeometry
		}
		*objects = append(*objects, item)
	}
	_, err := d.Token()
	return err
}

func (o mapObject) valid() bool {
	if o.Kind == "building" {
		if o.Height == nil || *o.Height < 1 || *o.Height > 1000 || (o.Color != nil && !mapColor.MatchString(*o.Color)) {
			return false
		}
	} else if o.Height != nil || o.Color != nil {
		return false
	}
	n := len(o.Points)
	if n == 0 || n > 256 {
		return false
	}
	var area mapNumber
	for i, p := range o.Points {
		if len(p) != 2 || p[0] < 0 || p[0] > 1 || p[1] < 0 || p[1] > 1 {
			return false
		}
		if i > 0 {
			q := o.Points[i-1]
			if p[0] == q[0] && p[1] == q[1] {
				return false
			}
			area += q[0]*p[1] - q[1]*p[0]
		}
	}
	switch o.Kind {
	case "tree":
		return n == 1
	case "road", "cycleway", "path", "river":
		return n >= 2
	case "building", "water", "forest", "grass", "farm", "park":
		a, b := o.Points[n-1], o.Points[0]
		area += a[0]*b[1] - a[1]*b[0]
		return n >= 3 && (a[0] != b[0] || a[1] != b[1]) && math.Abs(float64(area)) > 1e-14
	}
	return false
}

func mapAddress(style string, x, y int) bool {
	return (style == "game" || style == "realistic") && x >= 0 && x < 16384 && y >= 0 && y < 16384
}

func (t *mapTile) read(data []byte) bool {
	d := json.NewDecoder(bytes.NewReader(data))
	d.DisallowUnknownFields()
	if !utf8.Valid(data) || d.Decode(t) != nil || d.Decode(new(json.RawMessage)) != io.EOF ||
		t.Version != 1 || t.X == nil || t.Y == nil || !mapAddress(t.Style, *t.X, *t.Y) ||
		len(t.Heights) != 65*65 || t.Objects == nil ||
		t.Credit == "" || len(t.Credit) > 240 || t.Credit != strings.TrimSpace(t.Credit) {
		return false
	}
	for _, c := range t.Credit {
		if unicode.IsControl(c) || unicode.In(c, unicode.Cf, unicode.Zl, unicode.Zp) {
			return false
		}
	}
	for _, h := range t.Heights {
		if h < -600 || h > 9200 {
			return false
		}
	}
	if t.Style == "game" {
		return t.Photo == nil
	}
	const rgbSize = 256 * 256 * 3
	if t.Photo == nil || len(*t.Photo) != base64.StdEncoding.EncodedLen(rgbSize) {
		return false
	}
	raw, err := base64.StdEncoding.Strict().DecodeString(*t.Photo)
	return err == nil && len(raw) == rgbSize
}
