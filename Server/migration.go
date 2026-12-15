package main

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

// These are the complete tables of the original inline SQLite backend.
// Explicit column lists keep authentication bytes and opaque IDs intact.
// Source rowid order determines new identity sequence order for tied times.
type importTable struct{ name, columns string }

var coreTables = []importTable{
	{"accounts", "id,username,name,salt,password_hash,meters,ascent,seconds,rides,wins"},
	{"account_emails", "account,email"},
	{"sessions", "digest,account,expires"},
	{"sprints", "account,world,best"},
	{"friendships", "first_id,second_id,sender,confirmed"},
	{"planned", "id,room,host,starts_at,title,world,route_name,band"},
	{"invitations", "ride,guest,rsvp"},
	{"auth_challenges", "digest,email,action,created,expires,code_hash,attempts,owner,username,name,salt,password_hash,session"},
	{"companion", "account,kind,id,version,record,file_bytes,gpx,fit,csv"},
}

// Older snapshots can predate any of these features.
var featureTables = []importTable{
	{"calendar_feeds", "account,digest"},
	{"connections", "account,provider,athlete,credentials"},
	{"link_attempts", "account,provider,session,proof,expires"},
	{"upload_receipts", "account,provider,fingerprint,upload,result,expires"},
	{"clubs", "id,name,owner"},
	{"club_members", "club,account"},
	{"club_invitations", "club,account,expires"},
	{"club_links", "digest,club,single_use,expires,redeemed_by"},
	{"map_demand", "x,y,visits,completed"},
	{"map_tiles", "id,style,x,y,digest,tile,uploader"},
	{"shifting_calibrations", "id,received_at,trainer,cog,chainring_teeth,cog_teeth,payload"},
	{"hardware_support_tickets", "id,received_at,package"},
}

// Import only from a stopped service or a consistent SQLite online backup.
// Do not create a missing source or overwrite a database that has accepted writes.
func importSQLite(ctx context.Context, dst *store, path string) (int64, error) {
	if !dst.postgres {
		return 0, errors.New("import requires PostgreSQL")
	}
	absolute, err := filepath.Abs(path)
	if err != nil {
		return 0, err
	}
	if st, err := os.Stat(absolute); err != nil || !st.Mode().IsRegular() || st.Size() == 0 {
		return 0, errors.New("missing or empty SQLite snapshot")
	}
	u := url.URL{Scheme: "file", Path: absolute, RawQuery: "mode=ro&_pragma=query_only(1)&_pragma=busy_timeout(5000)"}
	src, err := sql.Open("sqlite", u.String())
	if err != nil {
		return 0, err
	}
	defer src.Close()
	in, err := src.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return 0, err
	}
	defer in.Rollback()
	var check string
	if err = in.QueryRowContext(ctx, "PRAGMA integrity_check").Scan(&check); err != nil || check != "ok" {
		return 0, errors.New("invalid SQLite snapshot")
	}
	var issues int
	if err = in.QueryRowContext(ctx, "SELECT COUNT(*) FROM pragma_foreign_key_check").Scan(&issues); err != nil || issues != 0 {
		return 0, errors.New("broken references in SQLite snapshot")
	}
	if err = in.QueryRowContext(ctx, `SELECT COUNT(*) FROM pragma_table_info('companion') WHERE name IN ('gpx_key','fit_key','csv_key')`).Scan(&issues); err != nil {
		return 0, err
	}
	if issues > 0 {
		if err = in.QueryRowContext(ctx, "SELECT COUNT(*) FROM companion WHERE coalesce(gpx_key,fit_key,csv_key) IS NOT NULL").Scan(&issues); err != nil || issues != 0 {
			return 0, errors.New("snapshot uses external objects; an inline SQLite source is required")
		}
	}
	out, err := dst.BeginTx(ctx, nil)
	if err != nil {
		return 0, err
	}
	defer out.Rollback()
	if _, err = out.ExecContext(ctx, "SELECT pg_advisory_xact_lock(735104366939)"); err != nil {
		return 0, err
	}
	importTables := append(coreTables, featureTables...)
	var tables []string
	for _, t := range importTables {
		tables = append(tables, t.name)
	}
	if _, err = out.ExecContext(ctx, "LOCK TABLE "+strings.Join(tables, ",")+" IN SHARE ROW EXCLUSIVE MODE"); err != nil {
		return 0, err
	}
	for _, t := range importTables {
		var exists bool
		if err = out.QueryRowContext(ctx, "SELECT EXISTS(SELECT 1 FROM "+t.name+")").Scan(&exists); err != nil {
			return 0, err
		}
		if exists {
			return 0, errors.New("refusing to import into a nonempty PostgreSQL database")
		}
	}
	var count int64
	for i, t := range importTables {
		if i >= len(coreTables) {
			var present bool
			if err := in.QueryRowContext(ctx, "SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE type='table' AND name=$1)", t.name).Scan(&present); err != nil {
				return 0, err
			}
			if !present {
				continue
			}
		}
		if t.name == "map_tiles" {
			var next int64
			if err := in.QueryRowContext(ctx, "SELECT coalesce(max(seq),0) FROM sqlite_sequence WHERE name='map_tiles'").Scan(&next); err != nil {
				return 0, err
			}
			if next >= 1<<32 {
				return 0, errors.New("map review IDs exceed the reserved SQLite range")
			}
		}
		n, err := copyTable(ctx, in, out, t.name, t.columns)
		if err != nil {
			return 0, fmt.Errorf("copy %s: %w", t.name, err)
		}
		count += n
	}
	if err = out.Commit(); err != nil {
		return 0, err
	}
	return count, nil
}

func copyTable(ctx context.Context, in, out *sql.Tx, name, columns string) (int64, error) {
	rows, err := in.QueryContext(ctx, "SELECT "+columns+" FROM "+name+" ORDER BY rowid")
	if err != nil {
		return 0, err
	}
	defer rows.Close()
	names := strings.Split(columns, ",")
	vars, ptrs := make([]any, len(names)), make([]any, len(names))
	params := make([]string, len(names))
	for i := range names {
		ptrs[i] = &vars[i]
		params[i] = "$" + strconv.Itoa(i+1)
	}
	stmt, err := out.PrepareContext(ctx, "INSERT INTO "+name+"("+columns+") VALUES("+strings.Join(params, ",")+")")
	if err != nil {
		return 0, err
	}
	defer stmt.Close()
	var count int64
	for rows.Next() {
		if err = rows.Scan(ptrs...); err != nil {
			return 0, err
		}
		if _, err = stmt.ExecContext(ctx, vars...); err != nil {
			return 0, err
		}
		count++
	}
	if err = rows.Err(); err != nil {
		return 0, err
	}
	var stored int64
	if err = out.QueryRowContext(ctx, "SELECT COUNT(*) FROM "+name).Scan(&stored); err != nil {
		return 0, err
	}
	if stored != count {
		return 0, errors.New("row count mismatch")
	}
	return count, nil
}
