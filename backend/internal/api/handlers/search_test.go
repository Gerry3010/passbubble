// Copyright (C) 2026 Gerald Hofbauer <info@geraldhofbauer.net>
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as
// published by the Free Software Foundation, either version 3 of the
// License, or (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU Affero General Public License for more details.
//
// You should have received a copy of the GNU Affero General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/>.

package handlers

import (
	"context"
	"sort"
	"strings"
	"testing"

	"github.com/google/uuid"
)

func TestSearchConditionOneClausePerWord(t *testing.T) {
	cond, args := searchCondition("  ionos \t neu ", 2)
	if got := strings.Count(cond, " AND "); got != 1 {
		t.Fatalf("want two clauses joined by AND, got %q", cond)
	}
	if !strings.Contains(cond, "$2") || !strings.Contains(cond, "$3") || strings.Contains(cond, "$4") {
		t.Fatalf("placeholders should be $2 and $3: %q", cond)
	}
	if len(args) != 2 || args[0] != "%ionos%" || args[1] != "%neu%" {
		t.Fatalf("args = %v", args)
	}
}

func TestSearchConditionEscapesLikeWildcards(t *testing.T) {
	_, args := searchCondition(`50%_off a\b`, 1)
	if args[0] != `%50\%\_off%` || args[1] != `%a\\b%` {
		t.Fatalf("args = %v", args)
	}
}

func TestSearchConditionCapsWords(t *testing.T) {
	_, args := searchCondition(strings.Repeat("w ", maxSearchWords+5), 1)
	if len(args) != maxSearchWords {
		t.Fatalf("want %d words, got %d", maxSearchWords, len(args))
	}
	if cond, _ := searchCondition("   ", 1); cond != "" {
		t.Fatalf("blank query should give no clause, got %q", cond)
	}
}

// Every word has to occur in the name, URL or match patterns, in any order.
func TestSearchEntriesMatchesWordsInAnyOrder(t *testing.T) {
	pool := testDB(t)
	ctx := context.Background()

	var owner string
	if err := pool.QueryRow(ctx, `
		INSERT INTO users (email, name, status, password_hash, pub_x25519, pub_mlkem768,
		                   enc_priv_x25519, enc_priv_mlkem768, kdf_salt)
		VALUES ($1, 'search', 'active', 'x', 'x', 'x', 'x', 'x', 'x')
		RETURNING id`, "search-"+uuid.NewString()+"@example.test").Scan(&owner); err != nil {
		t.Fatalf("insert user: %v", err)
	}
	t.Cleanup(func() { _, _ = pool.Exec(ctx, `DELETE FROM users WHERE id=$1`, owner) })

	add := func(name, url string, patterns []string) {
		t.Helper()
		var id string
		if err := pool.QueryRow(ctx, `
			INSERT INTO entries (owner_id, type, name, url, match_patterns, encrypted_data, data_nonce)
			VALUES ($1, 'password', $2, $3, $4, 'blob', 'nonce') RETURNING id`,
			owner, name, url, patterns).Scan(&id); err != nil {
			t.Fatalf("insert entry: %v", err)
		}
		t.Cleanup(func() { _, _ = pool.Exec(ctx, `DELETE FROM entries WHERE id=$1`, id) })
	}
	add("Neu IONOS", "https://login.ionos.de", nil)
	add("IONOS alt", "", []string{"hosting.example"})
	add("50% off_shop", "", nil)
	add("Hetzner", "https://hetzner.com", nil)

	search := func(q string) []string {
		t.Helper()
		got, err := searchEntries(ctx, pool, owner, q)
		if err != nil {
			t.Fatalf("search %q: %v", q, err)
		}
		names := make([]string, len(got))
		for i, e := range got {
			names[i] = e.Name
		}
		sort.Strings(names)
		return names
	}
	expect := func(q string, want ...string) {
		t.Helper()
		got := search(q)
		if strings.Join(got, "|") != strings.Join(want, "|") {
			t.Fatalf("search %q = %v, want %v", q, got, want)
		}
	}

	expect("ionos neu", "Neu IONOS")
	expect("neu  ionos", "Neu IONOS")
	expect("ionos", "IONOS alt", "Neu IONOS")
	expect("login.ionos neu", "Neu IONOS")
	expect("alt hosting.example", "IONOS alt")
	expect("ionos hetzner")
	// % and _ are literal characters, not wildcards.
	expect("50%", "50% off_shop")
	expect("_shop", "50% off_shop")
	expect("n_u")
}
