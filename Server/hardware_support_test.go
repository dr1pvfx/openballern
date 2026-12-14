package main

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestHardwareSupportTicket(t *testing.T) {
	f := local(t)
	var guest ticket
	f.api(t, "/v1/guest", map[string]string{}, "", 200, &guest)
	path := "/v1/hardware-support"
	model := "Fixture Trainer"
	id := "E179B183-C898-4801-902F-A1C08D94B0CB"
	p := hardwareSupportPackage{SchemaVersion: 1, ID: id, AppVersion: "0.1.2", MacOS: "14.4.0", Transport: "bluetooth",
		Model: model, Firmware: "1.2.3", Notes: "Wake it, scan and pedal.\nNo speed data.",
		Bluetooth: &hardwareCapture{
			AdvertisedServices: []string{"1826"}, Outcome: "complete",
			Services: []hardwareService{{UUID: "1826", Characteristics: []hardwareCharacteristic{
				{UUID: "2AD2", Properties: 16, Samples: []string{"000102"}},
			}}},
		}}
	f.api(t, path, p, "", 401, nil)
	var receipt hardwareSupportReceipt
	f.api(t, path, p, guest.Token, 201, &receipt)
	if receipt.TicketID != id {
		t.Fatalf("receipt %+v", receipt)
	}
	p.ID = strings.ToLower(id)
	f.api(t, path, p, guest.Token, 200, &receipt)
	p.Notes = "Different report"
	f.api(t, path, p, guest.Token, 409, nil)
	f.api(t, path, nil, guest.Token, 404, nil)

	var stored string
	var count int
	if err := f.app.db.QueryRow("SELECT package FROM hardware_support_tickets WHERE id=$1", id).Scan(&stored); err != nil {
		t.Fatal(err)
	}
	if err := f.app.db.QueryRow("SELECT count(*) FROM hardware_support_tickets").Scan(&count); err != nil || count != 1 {
		t.Fatalf("found %d reports, err %v", count, err)
	}
	var saved hardwareSupportPackage
	if err := json.Unmarshal([]byte(stored), &saved); err != nil || saved.Model != model || saved.Notes == p.Notes ||
		saved.Bluetooth == nil || !saved.Bluetooth.valid() || strings.Contains(stored, guest.Token) ||
		strings.Contains(stored, guest.ID) {
		t.Fatalf("unexpected stored report %s: %v", stored, err)
	}
}

func TestHardwareSupportRejectsUnexpectedData(t *testing.T) {
	f := local(t)
	var guest ticket
	f.api(t, "/v1/guest", map[string]string{}, "", 200, &guest)
	path := "/v1/hardware-support"
	p := map[string]any{
		"schemaVersion": 1, "id": "E179B183-C898-4801-902F-A1C08D94B0CB", "appVersion": "0.1.2",
		"macOS": "14.4.0", "transport": "usb", "model": "Fixture", "notes": "Device does not appear.",
		"serialNumber": "1234",
	}
	f.api(t, path, p, guest.Token, 400, nil)
	delete(p, "serialNumber")
	p["bluetooth"] = map[string]any{"outcome": "complete"}
	f.api(t, path, p, guest.Token, 400, nil)
	delete(p, "bluetooth")
	p["notes"] = strings.Repeat("x", maxHardwarePackage+1)
	f.api(t, path, p, guest.Token, 400, nil)
	p["notes"] = "Manufacturer app recognizes it. This app does not."
	f.api(t, path, p, guest.Token, 201, nil)
}

func TestHardwareCaptureBounds(t *testing.T) {
	c := hardwareCapture{Outcome: "complete", AdvertisedServices: []string{"1826"}}
	characteristic := hardwareCharacteristic{
		UUID: "92E3D11F-08F8-45E6-BA02-B3E10FC97D24", Properties: 0x10,
		Samples: []string{strings.Repeat("ab", 64)},
	}
	c.Services = []hardwareService{{UUID: "1826"}}
	for range 8 {
		c.Services[0].Characteristics = append(c.Services[0].Characteristics, characteristic)
	}
	if !c.valid() {
		t.Fatal("bounded diagnostics rejected")
	}
	c.Services[0].Characteristics = append(c.Services[0].Characteristics, characteristic)
	if c.valid() {
		t.Fatal("too many sampled characteristics accepted")
	}
	c.Services[0].Characteristics = []hardwareCharacteristic{characteristic}
	c.Services[0].Characteristics[0].Samples = []string{"abc"}
	if c.valid() {
		t.Fatal("malformed notification sample accepted")
	}
}
