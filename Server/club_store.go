package main

import (
	"crypto/sha256"
	"database/sql"
	"errors"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"
)

const clubSchema = `
CREATE TABLE IF NOT EXISTS clubs (
 id TEXT PRIMARY KEY, name TEXT NOT NULL, owner TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE
);
CREATE TABLE IF NOT EXISTS club_members (
 club TEXT NOT NULL REFERENCES clubs(id) ON DELETE CASCADE,
 account TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
 PRIMARY KEY(club,account)
);
CREATE INDEX IF NOT EXISTS memberships_by_account ON club_members(account,club);
CREATE TABLE IF NOT EXISTS club_invitations (
 club TEXT NOT NULL REFERENCES clubs(id) ON DELETE CASCADE,
 account TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
 expires INTEGER NOT NULL, PRIMARY KEY(club,account)
);
CREATE INDEX IF NOT EXISTS club_invitations_by_account ON club_invitations(account,club);
CREATE INDEX IF NOT EXISTS club_invitations_expiry ON club_invitations(expires);
CREATE TABLE IF NOT EXISTS club_links (
 digest BLOB PRIMARY KEY, club TEXT NOT NULL REFERENCES clubs(id) ON DELETE CASCADE,
 single_use INTEGER NOT NULL CHECK(single_use IN (0,1)), expires INTEGER NOT NULL,
 redeemed_by TEXT REFERENCES accounts(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS club_links_by_club ON club_links(club);
CREATE INDEX IF NOT EXISTS club_links_expiry ON club_links(expires);
`

const (
	maxAccountClubs = 32
	maxClubMembers  = 256
	maxClubInvites  = 128
	clubInviteLife  = 7 * 24 * time.Hour
)

var (
	clubUnavailable   = problem{404, "Club unavailable."}
	inviteUnavailable = problem{404, "This club invitation is unavailable or has expired."}
	clubListFull      = problem{409, "You can belong to up to 32 clubs."}
	clubFull          = problem{409, "This club is full."}
	clubInvitesFull   = problem{409, "Too many active invitations. Try again after some expire."}
)

type clubSummary struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Owner       string `json:"owner"`
	Owned       bool   `json:"owned"`
	MemberCount int    `json:"memberCount"`
}

type clubInvitation struct {
	ID    string `json:"id"`
	Name  string `json:"name"`
	Owner string `json:"owner"`
}

type clubsView struct {
	Clubs       []clubSummary    `json:"clubs"`
	Invitations []clubInvitation `json:"invitations"`
}

type clubMember struct {
	Username string `json:"username"`
	Name     string `json:"name"`
}

type clubDetails struct {
	clubSummary
	Members []clubMember `json:"members"`
}

const clubSummaryFields = `c.id,c.name,a.username,c.owner=$1,
 (SELECT count(*) FROM club_members roster WHERE roster.club=c.id)`

func (c *clubSummary) scan(row interface{ Scan(...any) error }) error {
	return row.Scan(&c.ID, &c.Name, &c.Owner, &c.Owned, &c.MemberCount)
}

func (s *store) clubs(account string, now int64) (clubsView, error) {
	var out clubsView
	err := s.transaction(func(tx *sql.Tx) error {
		out = clubsView{Clubs: []clubSummary{}, Invitations: []clubInvitation{}}
		rows, err := tx.Query(`SELECT `+clubSummaryFields+` FROM club_members m
			JOIN clubs c ON c.id=m.club JOIN accounts a ON a.id=c.owner
			WHERE m.account=$2 ORDER BY lower(c.name),c.id`, account, account)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var club clubSummary
			if err := club.scan(rows); err != nil {
				return err
			}
			out.Clubs = append(out.Clubs, club)
		}
		if err := rows.Err(); err != nil {
			return err
		}
		rows, err = tx.Query(`SELECT c.id,c.name,a.username FROM club_invitations i
			JOIN clubs c ON c.id=i.club JOIN accounts a ON a.id=c.owner
			WHERE i.account=$1 AND i.expires>$2 ORDER BY i.expires DESC,c.id`, account, now)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var invite clubInvitation
			if err := rows.Scan(&invite.ID, &invite.Name, &invite.Owner); err != nil {
				return err
			}
			out.Invitations = append(out.Invitations, invite)
		}
		return rows.Err()
	})
	return out, err
}

func (s *store) club(id, account string) (clubDetails, error) {
	var out clubDetails
	err := s.transaction(func(tx *sql.Tx) error {
		out = clubDetails{Members: []clubMember{}}
		err := out.scan(tx.QueryRow(`SELECT `+clubSummaryFields+` FROM club_members m
			JOIN clubs c ON c.id=m.club JOIN accounts a ON a.id=c.owner WHERE m.club=$2 AND m.account=$3`, account, id, account))
		if errors.Is(err, sql.ErrNoRows) {
			return clubUnavailable
		}
		if err != nil {
			return err
		}
		rows, err := tx.Query(`SELECT a.username,a.name FROM club_members m
			JOIN accounts a ON a.id=m.account WHERE m.club=$1 ORDER BY a.username`, id)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var member clubMember
			if err := rows.Scan(&member.Username, &member.Name); err != nil {
				return err
			}
			out.Members = append(out.Members, member)
		}
		return rows.Err()
	})
	return out, err
}

func clubName(raw string) (string, bool) {
	name := strings.TrimSpace(raw)
	return name, name != "" && utf8.RuneCountInString(name) <= 60 &&
		strings.IndexFunc(name, func(r rune) bool { return !unicode.IsPrint(r) }) == -1
}

func createClub(tx *sql.Tx, account, name string) (string, error) {
	name, ok := clubName(name)
	if !ok {
		return "", problem{400, "Enter a club name of 1–60 printable characters."}
	}
	id := randomID(16)
	if _, err := tx.Exec("INSERT INTO clubs(id,name,owner) VALUES($1,$2,$3)", id, name, account); err != nil {
		return "", err
	}
	return id, addClubMember(tx, id, account)
}

func addClubMember(tx *sql.Tx, club, account string) error {
	var already bool
	var clubSize, joined int
	err := tx.QueryRow(`SELECT count(*),count(CASE WHEN account=$1 THEN 1 END)>0,
		(SELECT count(*) FROM club_members WHERE account=$2) FROM club_members WHERE club=$3`, account, account, club).
		Scan(&clubSize, &already, &joined)
	if err != nil {
		return err
	}
	if !already {
		switch {
		case joined >= maxAccountClubs:
			return clubListFull
		case clubSize >= maxClubMembers:
			return clubFull
		}
		if _, err := tx.Exec("INSERT INTO club_members(club,account) VALUES($1,$2)", club, account); err != nil {
			return err
		}
	}
	_, err = tx.Exec("DELETE FROM club_invitations WHERE club=$1 AND account=$2", club, account)
	return err
}

func requireClubOwner(tx *sql.Tx, club, owner string) error {
	var exists bool
	if err := tx.QueryRow("SELECT EXISTS(SELECT 1 FROM clubs WHERE id=$1 AND owner=$2)", club, owner).Scan(&exists); err != nil {
		return err
	}
	if !exists {
		return clubUnavailable
	}
	return nil
}

func inviteClubAccount(tx *sql.Tx, club, username string, now int64) error {
	username = strings.ToLower(strings.TrimPrefix(strings.TrimSpace(username), "@"))
	if !usernamePattern.MatchString(username) {
		return problem{400, "Enter an account username of 3–24 letters, numbers or underscores."}
	}
	var account string
	var member, invited bool
	err := tx.QueryRow(`SELECT id,EXISTS(SELECT 1 FROM club_members WHERE club=$1 AND account=a.id),
		EXISTS(SELECT 1 FROM club_invitations WHERE club=$2 AND account=a.id AND expires>$3)
		FROM accounts a WHERE username=$4`, club, club, now, username).Scan(&account, &member, &invited)
	if errors.Is(err, sql.ErrNoRows) {
		return missingRider
	}
	if err != nil {
		return err
	}
	if member {
		return problem{409, "This rider already belongs to the club."}
	}
	if invited {
		return nil
	}
	var sent, received int
	if err := tx.QueryRow(`SELECT
		(SELECT count(*) FROM club_invitations WHERE club=$1 AND expires>$2),
		(SELECT count(*) FROM club_invitations WHERE account=$3 AND expires>$4)`, club, now, account, now).
		Scan(&sent, &received); err != nil {
		return err
	}
	if sent >= maxClubInvites || received >= maxClubInvites {
		return clubInvitesFull
	}
	_, err = tx.Exec(`INSERT INTO club_invitations(club,account,expires) VALUES($1,$2,$3)
		ON CONFLICT(club,account) DO UPDATE SET expires=excluded.expires`, club, account, now+int64(clubInviteLife/time.Second))
	return err
}

func respondClub(tx *sql.Tx, club, account string, accept bool, now int64) error {
	res, err := tx.Exec("DELETE FROM club_invitations WHERE club=$1 AND account=$2 AND expires>$3", club, account, now)
	if err != nil {
		return err
	}
	if n, err := res.RowsAffected(); err != nil {
		return err
	} else if n == 0 {
		return inviteUnavailable
	}
	if accept {
		return addClubMember(tx, club, account)
	}
	return nil
}

func createClubLink(tx *sql.Tx, club string, once bool, now int64) (string, error) {
	var count int
	if err := tx.QueryRow("SELECT count(*) FROM club_links WHERE club=$1 AND expires>$2 AND redeemed_by IS NULL", club, now).Scan(&count); err != nil {
		return "", err
	}
	if count >= maxClubInvites {
		return "", clubInvitesFull
	}
	key := randomID(32)
	digest := sha256.Sum256([]byte(key))
	singleUse := 0
	if once {
		singleUse = 1
	}
	_, err := tx.Exec("INSERT INTO club_links(digest,club,single_use,expires) VALUES($1,$2,$3,$4)", digest[:], club, singleUse, now+int64(clubInviteLife/time.Second))
	return key, err
}

func redeemClubLink(tx *sql.Tx, account, token string, now int64) (string, error) {
	digest := sha256.Sum256([]byte(token))
	var club string
	var once bool
	var redeemed sql.NullString
	err := tx.QueryRow(`SELECT club,single_use,redeemed_by FROM club_links WHERE digest=$1 AND expires>$2`, digest[:], now).
		Scan(&club, &once, &redeemed)
	if errors.Is(err, sql.ErrNoRows) || (err == nil && redeemed.Valid && redeemed.String != account) {
		return "", inviteUnavailable
	}
	if err != nil {
		return "", err
	}
	if redeemed.Valid {
		var member bool
		err := tx.QueryRow("SELECT EXISTS(SELECT 1 FROM club_members WHERE club=$1 AND account=$2)", club, account).Scan(&member)
		if err == nil && !member {
			err = inviteUnavailable
		}
		return club, err
	}
	if err := addClubMember(tx, club, account); err != nil {
		return "", err
	}
	if once {
		_, err = tx.Exec("UPDATE club_links SET redeemed_by=$1 WHERE digest=$2", account, digest[:])
	}
	return club, err
}

func leaveClub(tx *sql.Tx, club, account string) error {
	res, err := tx.Exec(`DELETE FROM club_members WHERE club=$1 AND account=$2 AND
		EXISTS(SELECT 1 FROM clubs WHERE id=$3 AND owner<>$4)`, club, account, club, account)
	if err != nil {
		return err
	}
	n, err := res.RowsAffected()
	if err == nil && n == 0 {
		return clubUnavailable
	}
	return err
}
