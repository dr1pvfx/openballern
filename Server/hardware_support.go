package main

import (
	"encoding/json"
	"io"
	"net/http"
	"regexp"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"
)

const hardwareSupportSchema = `
CREATE TABLE IF NOT EXISTS hardware_support_tickets (
 id TEXT PRIMARY KEY, received_at INTEGER NOT NULL, package TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS hardware_support_received ON hardware_support_tickets(received_at,id);
`

const maxHardwarePackage = 40 << 10

type hardwareSupportPackage struct {
	SchemaVersion int              `json:"schemaVersion"`
	ID            string           `json:"id"`
	AppVersion    string           `json:"appVersion"`
	MacOS         string           `json:"macOS"`
	Transport     string           `json:"transport"`
	Model         string           `json:"model"`
	Firmware      string           `json:"firmware,omitempty"`
	Notes         string           `json:"notes"`
	Bluetooth     *hardwareCapture `json:"bluetooth,omitempty"`
}

type hardwareCapture struct {
	AdvertisedServices []string          `json:"advertisedServices"`
	CompanyID          *uint16           `json:"companyID,omitempty"`
	Outcome            string            `json:"outcome"`
	Services           []hardwareService `json:"services"`
}

type hardwareService struct {
	UUID            string                   `json:"uuid"`
	Characteristics []hardwareCharacteristic `json:"characteristics"`
}

type hardwareCharacteristic struct {
	UUID       string   `json:"uuid"`
	Properties uint16   `json:"properties"`
	Samples    []string `json:"samples,omitempty"`
}

type hardwareSupportReceipt struct {
	TicketID string `json:"ticketID"`
}

var (
	hardwareTicketID = regexp.MustCompile(`(?i)^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$`)
	bluetoothUUID    = regexp.MustCompile(`^[0-9A-F]{4}([0-9A-F]{4})?$|^[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}$`)
	bluetoothSample  = regexp.MustCompile(`^([0-9a-f]{2}){1,64}$`)
)

func hardwareText(value string, limit int, multiline bool) bool {
	if strings.TrimSpace(value) == "" || len(value) > limit || !utf8.ValidString(value) {
		return false
	}
	for _, r := range value {
		if unicode.IsControl(r) && !(multiline && (r == '\n' || r == '\t')) {
			return false
		}
	}
	return true
}

func (p hardwareSupportPackage) valid() bool {
	if p.SchemaVersion != 1 || !hardwareTicketID.MatchString(p.ID) ||
		!hardwareText(p.AppVersion, 64, false) || !hardwareText(p.MacOS, 32, false) ||
		!hardwareText(p.Model, 120, false) || !hardwareText(p.Notes, 2400, true) ||
		(p.Firmware != "" && !hardwareText(p.Firmware, 80, false)) {
		return false
	}
	switch p.Transport {
	case "bluetooth":
		return p.Bluetooth == nil || p.Bluetooth.valid()
	case "ant_plus", "usb", "other":
		return p.Bluetooth == nil
	default:
		return false
	}
}

func (c hardwareCapture) valid() bool {
	switch c.Outcome {
	case "advertisementOnly", "complete", "partial", "connectionFailed", "timedOut", "disconnected":
	default:
		return false
	}
	if len(c.AdvertisedServices) > 24 || len(c.Services) > 12 {
		return false
	}
	for _, uuid := range c.AdvertisedServices {
		if !bluetoothUUID.MatchString(uuid) {
			return false
		}
	}
	sampled := 0
	for _, service := range c.Services {
		if !bluetoothUUID.MatchString(service.UUID) || len(service.Characteristics) > 16 {
			return false
		}
		for _, char := range service.Characteristics {
			if !bluetoothUUID.MatchString(char.UUID) || char.Properties > 0x3ff || len(char.Samples) > 3 {
				return false
			}
			if len(char.Samples) > 0 {
				sampled++
				for _, sample := range char.Samples {
					if !bluetoothSample.MatchString(sample) {
						return false
					}
				}
			}
		}
	}
	return sampled <= 8
}

func (a *app) hardwareSupport(w http.ResponseWriter, r *http.Request, s session) {
	if !a.allow(w, "hardware:ip:"+a.source(r), 10, 1.0/60) ||
		!a.allow(w, "hardware:session:"+s.ID, 6, 1.0/120) {
		return
	}
	var p hardwareSupportPackage
	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxHardwarePackage))
	decoder.DisallowUnknownFields()
	if decoder.Decode(&p) != nil || decoder.Decode(new(any)) != io.EOF || !p.valid() {
		fail(w, 400, "Invalid hardware support package")
		return
	}
	p.ID = strings.ToUpper(p.ID)
	body, err := json.Marshal(p)
	if err != nil {
		unavailable(w)
		return
	}
	res, err := a.db.ExecContext(r.Context(), `INSERT INTO hardware_support_tickets(id,received_at,package)
		VALUES($1,$2,$3) ON CONFLICT(id) DO NOTHING`, p.ID, time.Now().Unix(), string(body))
	if err != nil {
		unavailable(w)
		return
	}
	if count, err := res.RowsAffected(); err != nil {
		unavailable(w)
		return
	} else if count == 1 {
		reply(w, 201, hardwareSupportReceipt{p.ID})
		return
	}
	var previous string
	if err := a.db.QueryRowContext(r.Context(), "SELECT package FROM hardware_support_tickets WHERE id=$1", p.ID).Scan(&previous); err != nil {
		unavailable(w)
		return
	}
	if previous != string(body) {
		fail(w, 409, "Ticket ID already has a different package")
		return
	}
	reply(w, 200, hardwareSupportReceipt{p.ID})
}
