package summary

import (
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func post(body string) *http.Request {
	r := httptest.NewRequest("POST", "/api/summary", strings.NewReader(body))
	r.Host, r.RemoteAddr = "127.0.0.1:8787", "127.0.0.1:4567"
	r.Header.Set("Content-Type", "application/json; charset=utf-8")
	return r
}

func TestRejectInvalidFacts(t *testing.T) {
	for name, body := range map[string]string{
		"malformed":        "{",
		"array":            "[" + factsJSON + "]",
		"second object":    factsJSON + "{}",
		"trailing junk":    factsJSON + "x",
		"over limit":       factsJSON + strings.Repeat(" ", maxRequestBytes+1-len(factsJSON)),
		"notes":            `{"mode":"sauna","durationSeconds":60,"notes":"private"}`,
		"prompt":           `{"mode":"sauna","durationSeconds":60,"prompt":"private"}`,
		"duplicate mode":   `{"mode":"unknown","mode":"sauna","durationSeconds":60}`,
		"case alias":       `{"mode":"sauna","DURATIONSECONDS":60}`,
		"unknown mode":     `{"mode":"sauna with extras","durationSeconds":60}`,
		"missing":          `{"mode":"sauna"}`,
		"null":             `{"mode":"sauna","durationSeconds":null}`,
		"fraction":         `{"mode":"sauna","durationSeconds":1.5}`,
		"string":           `{"mode":"sauna","durationSeconds":"60"}`,
		"negative":         `{"mode":"sauna","durationSeconds":-1}`,
		"too long":         `{"mode":"sauna","durationSeconds":86401}`,
		"negative average": `{"mode":"sauna","durationSeconds":60,"previousAverageSeconds":-1}`,
		"large average":    `{"mode":"sauna","durationSeconds":60,"previousAverageSeconds":86401}`,
	} {
		t.Run(name, func(t *testing.T) {
			serve(t, Local("fixture"), post(body), 400)
		})
	}
}

func TestLocalControls(t *testing.T) {
	h := Local("fixture")
	serve(t, Local(" "), post(factsJSON), 503)
	for _, tc := range []struct {
		name string
		edit func(*http.Request)
		want int
	}{
		{"path", func(r *http.Request) { r.URL.Path += "/" }, 404},
		{"method", func(r *http.Request) { r.Method = "GET" }, 405},
		{"type", func(r *http.Request) { r.Header.Set("Content-Type", "text/plain") }, 415},
		{"remote", func(r *http.Request) { r.RemoteAddr = "192.0.2.1:4567" }, 401},
		{"host", func(r *http.Request) { r.Host = "localhost:8787" }, 401},
		{"forwarded", func(r *http.Request) { r.Header.Set("Forwarded", "for=127.0.0.1") }, 401},
		{"proxy", func(r *http.Request) { r.Header.Set("X-Forwarded-For", "127.0.0.1") }, 401},
		{"origin", func(r *http.Request) { r.Header.Set("Origin", "http://localhost:4318") }, 403},
	} {
		t.Run(tc.name, func(t *testing.T) {
			r := post(factsJSON)
			tc.edit(r)
			if serve(t, h, r, tc.want).Get("Access-Control-Allow-Origin") != "" {
				t.Fatal("unexpected CORS grant")
			}
		})
	}
	for _, origin := range []string{"http://127.0.0.1:4317", "http://localhost:4317"} {
		r := post(factsJSON)
		r.Header.Set("Origin", origin)
		r.Method = "OPTIONS"
		headers := serve(t, h, r, 204)
		if headers.Get("Access-Control-Allow-Origin") != origin || headers.Get("Vary") != "Origin" ||
			headers.Get("Access-Control-Allow-Methods") != "POST" || headers.Get("Access-Control-Allow-Headers") != "Content-Type" {
			t.Fatalf("unexpected preflight headers %v", headers)
		}
		r.Method = "POST"
		if serve(t, h, r, 200, generated).Get("Access-Control-Allow-Origin") != origin {
			t.Fatalf("missing CORS for %s", origin)
		}
	}
}

const project = "https://auth.invalid/"
const publicFixture = "sb_publishable_fixture"
const verified = `{"id":"new","role":"authenticated","is_anonymous":false}`

func hostedPost() *http.Request {
	r := post(factsJSON)
	r.Host, r.RemoteAddr = "app.invalid", "192.0.2.1:4567"
	r.Header.Set("Origin", "https://app.invalid")
	r.Header.Set("Authorization", "Bearer session-fixture")
	r.Header.Set("Cookie", "private=fixture")
	return r
}

func TestHostedFromEnv(t *testing.T) {
	env := map[string]string{
		"VITE_SUPABASE_URL":             project,
		"VITE_SUPABASE_PUBLISHABLE_KEY": publicFixture,
	}
	fromEnv := func() http.Handler {
		return HostedFromEnv(func(name string) (string, bool) {
			value, ok := env[name]
			return value, ok
		})
	}
	serve(t, fromEnv(), hostedPost(), 503)
	env["OPENAI_API_KEY"] = "fixture"
	// Native requests use the same session token and have no Origin header.
	phone := hostedPost()
	phone.Header.Del("Origin")
	serve(t, fromEnv(), phone, 200, reply{authURL, 200, verified}, generated)
	env["VITE_SUPABASE_PUBLISHABLE_KEY"] = "sb_publishable_invalid!"
	serve(t, fromEnv(), hostedPost(), 503)
	env["VITE_SUPABASE_PUBLISHABLE_KEY"] = publicFixture
	env["SUPABASE_URL"] = project
	serve(t, fromEnv(), hostedPost(), 503)
	env["SUPABASE_PUBLISHABLE_KEY"] = publicFixture
	env["VITE_SUPABASE_URL"] = "https://different.invalid"
	serve(t, fromEnv(), hostedPost(), 200, reply{authURL, 200, verified}, generated)
	delete(env, "SUPABASE_URL")
	serve(t, fromEnv(), hostedPost(), 503)
}

func TestHostedAuth(t *testing.T) {
	for _, h := range []http.Handler{
		Hosted("fixture", "http://auth.invalid", publicFixture),
		Hosted("fixture", project+"path", publicFixture),
		Hosted("fixture", project, "wrong-kind"),
	} {
		serve(t, h, hostedPost(), 503)
	}
	h := Hosted("fixture", project, publicFixture)
	r := hostedPost()
	r.Header.Set("Origin", "https://other.invalid")
	serve(t, h, r, 403)
	r = hostedPost()
	r.Header.Add("Authorization", "Bearer other-fixture")
	serve(t, h, r, 401)
	for _, header := range []string{"", "Basic fixture", "Bearer ", "Bearer extra token", "Bearer " + strings.Repeat("x", 8192)} {
		r := hostedPost()
		r.Header.Set("Authorization", header)
		serve(t, h, r, 401)
	}
	for name, response := range map[string]reply{
		"transport":    {authURL, 0, ""},
		"redirect":     {authURL, 307, ""},
		"denied":       {authURL, 401, verified},
		"malformed":    {authURL, 200, "{"},
		"trailing":     {authURL, 200, verified + "{}"},
		"missing flag": {authURL, 200, `{"id":"x","role":"authenticated"}`},
		"null flag":    {authURL, 200, `{"id":"x","role":"authenticated","is_anonymous":null}`},
		"anonymous":    {authURL, 200, `{"id":"x","role":"authenticated","is_anonymous":true}`},
		"wrong role":   {authURL, 200, `{"id":"x","role":"anon","is_anonymous":false}`},
		"missing id":   {authURL, 200, `{"role":"authenticated","is_anonymous":false}`},
	} {
		t.Run(name, func(t *testing.T) {
			serve(t, h, hostedPost(), 401, response)
		})
	}
}

func TestHostedRates(t *testing.T) {
	h := Hosted("fixture", project, publicFixture)
	for user := 0; user < 5; user++ {
		account := reply{authURL, 200, fmt.Sprintf(`{"id":"user%d","role":"authenticated","is_anonymous":false}`, user)}
		for i := 0; i < 6; i++ {
			serve(t, h, hostedPost(), 200, account, generated)
		}
		r := hostedPost()
		r.Header.Set("Authorization", "Bearer refreshed-fixture")
		serve(t, h, r, 429, account)
	}
	newUser := reply{authURL, 200, verified}
	serve(t, h, hostedPost(), 429, newUser)
	h.(*service).until = time.Time{}
	serve(t, h, hostedPost(), 200, newUser, generated)
}
