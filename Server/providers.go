package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"
)

// Only these service origins (defined in newConnections) receive credentials.
// https://developers.strava.com/docs/authentication/
// https://forum.intervals.icu/t/intervals-icu-oauth-support/2759
// https://ridewithgps.com/api/v1/doc/authentication
type provider struct {
	id, name, base, scope string
	clientID, secret      string
}

func (p provider) authorize(callback, state, verifier string) string {
	q := url.Values{"client_id": {p.clientID}, "redirect_uri": {callback}, "state": {state}, "response_type": {"code"}}
	if p.id != "ridewithgps" {
		q.Set("scope", p.scope)
	}
	if p.id == "strava" {
		q.Set("approval_prompt", "force")
	}
	if p.id == "intervals" {
		digest := sha256.Sum256([]byte(verifier))
		q.Set("code_challenge", base64.RawURLEncoding.EncodeToString(digest[:]))
		q.Set("code_challenge_method", "S256")
	}
	return p.base + "/oauth/authorize?" + q.Encode()
}

func (p provider) permitted(scope string) bool {
	if p.id == "strava" && p.scope == "activity:read" {
		return canReadRides(scope)
	}
	return slices.Contains(strings.Fields(strings.ReplaceAll(scope, ",", " ")), p.scope)
}

var (
	badProvider = problem{502, "Unexpected provider response. Check your activities before retrying."}
	refreshLink = problem{409, "Access expired. Disconnect and reconnect on the website."}
	athleteID   = regexp.MustCompile(`^[a-zA-Z0-9_-]{1,64}$`)
)

// Bound response size and never forward provider error text, URLs, credentials or
// network errors. A failed transport might still have delivered the entire FIT.
func (c *connections) call(req *http.Request, out any) (int, error) {
	return c.callLimited(req, out, 256<<10)
}

func (c *connections) callLimited(req *http.Request, out any, limit int64) (int, error) {
	req.Header.Set("Accept", "application/json")
	resp, err := c.client.Do(req)
	if err != nil {
		return 0, problem{502, "Could not reach the provider. Check your activities before retrying."}
	}
	defer resp.Body.Close()
	code := resp.StatusCode
	switch {
	case code == 401 || code == 403:
		return code, refreshLink
	case code == 429:
		return code, problem{429, "Provider request limit reached. Try again later."}
	case code == 400 || code == 422:
		return code, problem{422, "The provider declined the request. Check the file and your activities."}
	case code == 404:
		return code, problem{404, "The provider could not find this upload."}
	case code < 200 || code >= 300:
		return code, badProvider
	}
	if out != nil {
		b, err := io.ReadAll(io.LimitReader(resp.Body, limit+1))
		if err != nil || int64(len(b)) > limit || json.Unmarshal(b, out) != nil {
			return code, badProvider
		}
	}
	return code, nil
}

func (p provider) tokenRequest(ctx context.Context, path string, fields map[string]string) *http.Request {
	contentType := "application/x-www-form-urlencoded"
	var body io.Reader
	if p.id == "ridewithgps" {
		contentType = "application/json"
		data, _ := json.Marshal(fields)
		body = bytes.NewReader(data)
	} else {
		values := url.Values{}
		for k, v := range fields {
			values.Set(k, v)
		}
		body = strings.NewReader(values.Encode())
	}
	req, _ := http.NewRequestWithContext(ctx, "POST", p.base+path, body)
	req.Header.Set("Content-Type", contentType)
	return req
}

func (c *connections) exchange(ctx context.Context, p provider, code, verifier, refresh string) (providerToken, error) {
	fields := map[string]string{"client_id": p.clientID, "client_secret": p.secret, "code": code}
	path := "/oauth/token"
	switch p.id {
	case "strava":
		fields["grant_type"] = "authorization_code"
		if refresh != "" {
			delete(fields, "code")
			fields["grant_type"] = "refresh_token"
			fields["refresh_token"] = refresh
		}
	case "intervals":
		path = "/api/oauth/token"
		fields["code_verifier"] = verifier
	case "ridewithgps":
		path = "/oauth/token.json"
		fields["grant_type"] = "authorization_code"
		fields["redirect_uri"] = c.callbackURL(p)
	}
	var v struct {
		Access    string `json:"access_token"`
		Refresh   string `json:"refresh_token"`
		Expires   int64  `json:"expires_at"`
		TokenType string `json:"token_type"`
		Scope     string `json:"scope"`
		UserID    int64  `json:"user_id"`
		Athlete   struct {
			ID json.RawMessage `json:"id"`
		} `json:"athlete"`
	}
	status, err := c.call(p.tokenRequest(ctx, path, fields), &v)
	if err != nil {
		if status == 400 {
			return providerToken{}, refreshLink
		}
		return providerToken{}, err
	}
	if v.Access == "" || strings.ContainsAny(v.Access, " \r\n\t") || !strings.EqualFold(v.TokenType, "Bearer") ||
		(v.Scope != "" && !p.permitted(v.Scope)) {
		return providerToken{}, badProvider
	}
	t := providerToken{Access: v.Access, Refresh: v.Refresh, Expires: v.Expires, Scope: v.Scope}
	switch p.id {
	case "strava":
		if v.Refresh == "" || v.Expires <= time.Now().Unix() {
			return providerToken{}, badProvider
		}
		if refresh != "" {
			return t, nil
		}
		var id int64
		if json.Unmarshal(v.Athlete.ID, &id) != nil || id <= 0 {
			return providerToken{}, badProvider
		}
		t.Athlete = strconv.FormatInt(id, 10)
	case "intervals":
		if !p.permitted(v.Scope) || json.Unmarshal(v.Athlete.ID, &t.Athlete) != nil || !athleteID.MatchString(t.Athlete) {
			return providerToken{}, badProvider
		}
	case "ridewithgps":
		if v.UserID <= 0 {
			return providerToken{}, badProvider
		}
		t.Athlete = strconv.FormatInt(v.UserID, 10)
	}
	return t, nil
}

func (c *connections) revoke(ctx context.Context, p provider, t providerToken) bool {
	var req *http.Request
	switch p.id {
	case "strava":
		req = p.tokenRequest(ctx, "/oauth/revoke", map[string]string{"token": t.Refresh, "token_type_hint": "refresh_token"})
		req.SetBasicAuth(p.clientID, p.secret)
	case "intervals":
		req, _ = http.NewRequestWithContext(ctx, "DELETE", p.base+"/api/v1/disconnect-app", nil)
		req.Header.Set("Authorization", "Bearer "+t.Access)
	case "ridewithgps":
		req = p.tokenRequest(ctx, "/oauth/revoke.json", map[string]string{"client_id": p.clientID, "client_secret": p.secret, "token": t.Access})
	default:
		return false
	}
	_, err := c.call(req, nil)
	return err == nil
}

func (a *app) access(ctx context.Context, id string, p provider, t providerToken) (string, error) {
	if p.id != "strava" || t.Expires > time.Now().Unix()+60 {
		return t.Access, nil
	}
	if t.ImportOnly {
		p.scope = "activity:read"
	}
	// Persist the replacement even when the caller disconnects during rotation.
	newToken, err := a.links.exchange(context.WithoutCancel(ctx), p, "", "", t.Refresh)
	if err != nil {
		return "", err
	}
	newToken.Athlete = t.Athlete
	newToken.ImportOnly = t.ImportOnly
	newToken.AutoUpload = t.AutoUpload
	newToken.ReadRides = t.ReadRides && (newToken.Scope == "" || canReadRides(newToken.Scope))
	res, err := a.db.Exec("UPDATE connections SET credentials=$1 WHERE account=$2 AND provider=$3 AND athlete=$4",
		a.links.seal(id, p, newToken), id, p.id, t.Athlete)
	if err != nil {
		return "", err
	}
	if n, _ := res.RowsAffected(); n != 1 {
		return "", refreshLink
	}
	if t.ReadRides && !newToken.ReadRides {
		return "", refreshLink
	}
	return newToken.Access, nil
}
