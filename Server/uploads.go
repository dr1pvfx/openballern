package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"mime/multipart"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"
)

const maxFIT = 8 << 20

type rideFile struct {
	account, name string
	data          []byte
}

// Check the FIT envelope and CRC before forwarding any bytes. Leave activity
// decoding to the destination. Read parts directly so files never spill to disk.
func validUploadFIT(data []byte) bool {
	if len(data) < 15 || (data[0] != 12 && data[0] != 14) || string(data[8:12]) != ".FIT" {
		return false
	}
	size := binary.LittleEndian.Uint32(data[4:8])
	if size == 0 || int64(size)+int64(data[0])+2 != int64(len(data)) {
		return false
	}
	var crc uint16
	for _, b := range data {
		crc ^= uint16(b)
		for range 8 {
			if crc&1 == 1 {
				crc = (crc >> 1) ^ 0xa001
			} else {
				crc >>= 1
			}
		}
	}
	return crc == 0
}

func readFIT(w http.ResponseWriter, r *http.Request) (rideFile, error) {
	var fit rideFile
	invalid := problem{400, "Choose one valid FIT file up to 8 MiB, a connected account and a ride name."}
	r.Body = http.MaxBytesReader(w, r.Body, maxFIT+16384)
	reader, err := r.MultipartReader()
	if err != nil {
		return fit, invalid
	}
	seen := map[string]bool{}
	for {
		part, err := reader.NextRawPart()
		if err == io.EOF {
			break
		}
		if err != nil || seen[part.FormName()] {
			return fit, invalid
		}
		field := part.FormName()
		seen[field] = true
		switch field {
		case "file":
			if part.FileName() == "" {
				return fit, invalid
			}
			fit.data, err = io.ReadAll(io.LimitReader(part, maxFIT+1))
			if len(fit.data) > maxFIT {
				return fit, problem{413, "Choose a FIT file up to 8 MiB."}
			}
			if err != nil || !validUploadFIT(fit.data) {
				return fit, invalid
			}
		case "name", "account":
			data, err := io.ReadAll(io.LimitReader(part, 801))
			if err != nil || len(data) > 800 || part.FileName() != "" || !utf8.Valid(data) {
				return fit, invalid
			}
			text := strings.TrimSpace(string(data))
			if field == "name" {
				if utf8.RuneCountInString(text) > 200 || strings.IndexFunc(text, unicode.IsControl) != -1 {
					return fit, invalid
				}
				fit.name = text
			} else {
				fit.account = text
			}
		default:
			return fit, invalid
		}
	}
	if fit.data == nil || fit.name == "" || fit.account == "" {
		return fit, invalid
	}
	return fit, nil
}

type uploadResult struct {
	Status   string `json:"status"`
	Upload   string `json:"uploadID,omitempty"`
	Activity string `json:"activityURL,omitempty"`
}

var uploadNumber = regexp.MustCompile(`^[1-9][0-9]{0,19}$`)
var intervalsActivity = regexp.MustCompile(`^i[0-9]+$`)
var processingFailed = problem{422, "The provider could not process this activity. Check your file and activities."}

func (a *app) sendRide(w http.ResponseWriter, r *http.Request, s session, p provider) {
	if !a.allow(w, "send:"+s.ID, 10, 1.0/60) {
		return
	}
	t, err := a.credentials(s.ID, p)
	if err != nil {
		socialReply(w, nil, err)
		return
	}
	// Consent may have changed since the app fetched the connection.
	if r.Header.Get("X-Openballern-Auto-Upload") != "" && (p.id != "strava" || !t.AutoUpload) {
		fail(w, 403, "Automatic uploads are off.")
		return
	}
	if t.ImportOnly {
		fail(w, 403, "Strava is connected for ride import only. Reconnect with upload access to share.")
		return
	}
	fit, err := readFIT(w, r)
	if err != nil {
		socialReply(w, nil, err)
		return
	}
	if fit.account != t.Athlete {
		fail(w, 409, "Linked account changed. Refresh connections before sharing.")
		return
	}

	// The same file from the app and browser shares a receipt. A repeated POST
	// returns the original job, so a client can resume polling without resending.
	hash := sha256.Sum256(fit.data)
	var saved string
	err = a.db.QueryRow("SELECT result FROM upload_receipts WHERE account=$1 AND provider=$2 AND fingerprint=$3 AND expires>$4",
		s.ID, p.id, hash[:], time.Now().Unix()).Scan(&saved)
	if err == nil {
		var out uploadResult
		if json.Unmarshal([]byte(saved), &out) != nil {
			unavailable(w)
			return
		}
		if out.Status == "complete" {
			out.Status = "duplicate"
		}
		reply(w, 200, out)
		return
	}
	if !errors.Is(err, sql.ErrNoRows) {
		unavailable(w)
		return
	}
	token, err := a.access(r.Context(), s.ID, p, t)
	if err != nil {
		socialReply(w, nil, err)
		return
	}
	out, err := a.links.submit(r.Context(), p, token, fit, hex.EncodeToString(hash[:16]))
	if err != nil {
		socialReply(w, nil, err)
		return
	}
	data, _ := json.Marshal(out)
	_, err = a.db.Exec(`INSERT INTO upload_receipts(account,provider,fingerprint,upload,result,expires)
		VALUES ($1,$2,$3,NULLIF($4,''),$5,$6) ON CONFLICT(account,provider,fingerprint)
		DO UPDATE SET upload=excluded.upload,result=excluded.result,expires=excluded.expires`,
		s.ID, p.id, hash[:], out.Upload, string(data), time.Now().Add(7*24*time.Hour).Unix())
	if err != nil {
		fail(w, 503, "Upload accepted but receipt unavailable. Check your activities before retrying.")
		return
	}
	reply(w, 200, out)
}

func (a *app) checkRide(w http.ResponseWriter, r *http.Request, s session, p provider) {
	id := r.PathValue("upload")
	if !uploadNumber.MatchString(id) || p.id == "intervals" {
		fail(w, 404, "Unknown upload.")
		return
	}
	var saved string
	err := a.db.QueryRow("SELECT result FROM upload_receipts WHERE account=$1 AND provider=$2 AND upload=$3 AND expires>$4",
		s.ID, p.id, id, time.Now().Unix()).Scan(&saved)
	if errors.Is(err, sql.ErrNoRows) {
		fail(w, 404, "Unknown or expired upload. Check your activities.")
		return
	}
	var out uploadResult
	if err != nil || json.Unmarshal([]byte(saved), &out) != nil {
		unavailable(w)
		return
	}
	if out.Status != "processing" {
		reply(w, 200, out)
		return
	}
	if !a.allow(w, "poll:"+s.ID, 8, 1) {
		return
	}
	t, err := a.credentials(s.ID, p)
	if err != nil {
		socialReply(w, nil, err)
		return
	}
	token, err := a.access(r.Context(), s.ID, p, t)
	if err != nil {
		socialReply(w, nil, err)
		return
	}
	path := "/api/v3/uploads/" + id
	if p.id == "ridewithgps" {
		path = "/api/v1/tasks/" + id + ".json"
	}
	req, _ := http.NewRequestWithContext(r.Context(), "GET", p.base+path, nil)
	req.Header.Set("Authorization", "Bearer "+token)
	out, err = a.links.uploadResponse(req, p, id)
	if err != nil {
		// A terminal rejection or missing task cannot resume. Keep pending
		// receipts on timeouts, rate limits and authorization failures.
		var failure problem
		if errors.As(err, &failure) && (failure.status == 404 || failure.status == 422) {
			if _, dbErr := a.db.Exec("DELETE FROM upload_receipts WHERE account=$1 AND provider=$2 AND upload=$3", s.ID, p.id, id); dbErr != nil {
				unavailable(w)
				return
			}
		}
		socialReply(w, nil, err)
		return
	}
	if out.Status != "processing" {
		data, _ := json.Marshal(out)
		_, err = a.db.Exec("UPDATE upload_receipts SET result=$1 WHERE account=$2 AND provider=$3 AND upload=$4", string(data), s.ID, p.id, id)
		if err != nil {
			unavailable(w)
			return
		}
	}
	reply(w, 200, out)
}

// https://developers.strava.com/docs/uploads/
// https://forum.intervals.icu/t/intervals-icu-api-integration-cookbook/80090
// https://ridewithgps.com/api/v1/doc/endpoints/trips
func (c *connections) submit(ctx context.Context, p provider, token string, fit rideFile, external string) (uploadResult, error) {
	var body bytes.Buffer
	form := multipart.NewWriter(&body)
	description := "Indoor trainer ride in openballern. Any route and elevation are simulated."
	var path string
	switch p.id {
	case "strava":
		path = "/api/v3/uploads"
		description = "Recorded with openballern · https://ballern.finn.wtf\nVirtual Ride. Speed and distance are simulated from recorded power."
		form.WriteField("data_type", "fit")
		form.WriteField("sport_type", "VirtualRide")
		// Strava infers stationary rides from missing coordinates. Forcing
		// trainer=1 here would suppress the map even for a VirtualRide.
		form.WriteField("visibility", "only_me")
		form.WriteField("external_id", external+".fit")
	case "intervals":
		q := url.Values{"name": {fit.name}, "description": {description}, "external_id": {external}}
		path = "/api/v1/athlete/0/activities?" + q.Encode()
	case "ridewithgps":
		path = "/api/v1/trips.json"
	}
	if p.id != "intervals" {
		form.WriteField("name", fit.name)
		form.WriteField("description", description)
	}
	part, err := form.CreateFormFile("file", "ride.fit")
	if err != nil {
		return uploadResult{}, err
	}
	part.Write(fit.data)
	form.Close()
	req, _ := http.NewRequestWithContext(ctx, "POST", p.base+path, &body)
	req.Header.Set("Content-Type", form.FormDataContentType())
	req.Header.Set("Authorization", "Bearer "+token)
	if p.id != "intervals" {
		return c.uploadResponse(req, p, "")
	}
	var v struct {
		ID         string `json:"id"`
		Activities []struct {
			ID string `json:"id"`
		} `json:"activities"`
	}
	status, err := c.call(req, &v)
	if err != nil {
		return uploadResult{}, err
	}
	if v.ID == "" && len(v.Activities) > 0 {
		v.ID = v.Activities[0].ID
	}
	out := uploadResult{Status: "complete"}
	if status == 200 {
		out.Status = "duplicate"
	}
	if intervalsActivity.MatchString(v.ID) {
		out.Activity = p.base + "/activities/" + v.ID
	} else if out.Status != "duplicate" || v.ID != "" {
		return uploadResult{}, badProvider
	}
	return out, nil
}

// Reconstruct links from trusted origins and numeric IDs only. Never follow a
// provider's task URL or expose arbitrary response text to the rider.
func (c *connections) uploadResponse(req *http.Request, p provider, want string) (uploadResult, error) {
	out := uploadResult{Status: "processing"}
	matches := func(id string) bool { return uploadNumber.MatchString(id) && (want == "" || id == want) }
	if p.id == "strava" {
		var v struct {
			ID       int64  `json:"id"`
			IDString string `json:"id_str"`
			Activity int64  `json:"activity_id"`
			Error    string `json:"error"`
		}
		if _, err := c.call(req, &v); err != nil {
			return uploadResult{}, err
		}
		out.Upload = strconv.FormatInt(v.ID, 10)
		if v.IDString != "" {
			if v.ID != 0 && v.IDString != out.Upload {
				return uploadResult{}, badProvider
			}
			out.Upload = v.IDString
		}
		if !matches(out.Upload) {
			return uploadResult{}, badProvider
		}
		if v.Error != "" {
			if !strings.Contains(strings.ToLower(v.Error), "duplicate of activity") {
				return uploadResult{}, processingFailed
			}
			out.Status = "duplicate"
		} else if v.Activity > 0 {
			out.Status = "complete"
			out.Activity = p.base + "/activities/" + strconv.FormatInt(v.Activity, 10)
		}
	} else {
		var v struct {
			Task struct {
				ID     int64  `json:"id"`
				Status string `json:"status"`
				Items  []struct {
					Type string `json:"item_type"`
					ID   int64  `json:"item_id"`
				} `json:"items"`
				Errors []struct {
					Code string `json:"code"`
				} `json:"errors"`
			} `json:"task"`
		}
		if _, err := c.call(req, &v); err != nil {
			return uploadResult{}, err
		}
		task := v.Task
		out.Upload = strconv.FormatInt(task.ID, 10)
		if !matches(out.Upload) {
			return uploadResult{}, badProvider
		}
		switch task.Status {
		case "pending":
		case "completed":
			if len(task.Errors) > 0 && task.Errors[0].Code == "duplicate" {
				out.Status = "duplicate"
			} else if len(task.Errors) > 0 || len(task.Items) == 0 || task.Items[0].Type != "trip" || task.Items[0].ID <= 0 {
				return uploadResult{}, processingFailed
			} else {
				out.Status = "complete"
				out.Activity = p.base + "/trips/" + strconv.FormatInt(task.Items[0].ID, 10)
			}
		default:
			return uploadResult{}, badProvider
		}
	}
	return out, nil
}
