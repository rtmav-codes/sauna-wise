package summary

import (
	"context"
	"encoding/json"
	"mime"
	"net"
	"net/http"
	"net/url"
	"regexp"
	"strings"
	"sync"
	"time"
)

const LocalAddr = "127.0.0.1:8787"
const Path = "/api/summary"
const maxRequestBytes = 8 << 10
const HandlerTimeout = 60 * time.Second

type service struct {
	key, project, publishable string
	client                    *http.Client
	local                     bool
	mu                        sync.Mutex
	until                     time.Time
	used                      map[string]int
	total                     int
}

func newService(key string) *service {
	return &service{key: strings.TrimSpace(key), client: &http.Client{
		Timeout:       HandlerTimeout,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}}
}

// Local is only mounted by the development server bound to LocalAddr.
func Local(key string) http.Handler {
	s := newService(key)
	s.local = true
	return s
}

// Use the web app's public project settings as a pair. A partial or invalid
// server override must fail closed instead of mixing two projects.
func HostedFromEnv(lookup func(string) (string, bool)) http.Handler {
	key, _ := lookup("OPENAI_API_KEY")
	project, hasProject := lookup("SUPABASE_URL")
	publishable, hasPublishable := lookup("SUPABASE_PUBLISHABLE_KEY")
	if !hasProject && !hasPublishable {
		project, _ = lookup("VITE_SUPABASE_URL")
		publishable, _ = lookup("VITE_SUPABASE_PUBLISHABLE_KEY")
	}
	return Hosted(key, project, publishable)
}

var publicKey = regexp.MustCompile(`^sb_publishable_[A-Za-z0-9_-]+$`)

// Hosted always requires a verified non-anonymous Supabase session.
func Hosted(key, project, publishable string) http.Handler {
	s := newService(key)
	publishable = strings.TrimSpace(publishable)
	if u, err := url.Parse(strings.TrimSpace(project)); err == nil && u.Scheme == "https" && u.Hostname() != "" &&
		u.User == nil && (u.Path == "" || u.Path == "/") && !u.ForceQuery && u.RawQuery == "" && u.Fragment == "" &&
		publicKey.MatchString(publishable) {
		s.project, s.publishable = "https://"+u.Host, publishable
	}
	return s
}

func (s *service) user(ctx context.Context, r *http.Request) string {
	if s.local {
		host, _, _ := net.SplitHostPort(r.RemoteAddr)
		if host != "127.0.0.1" || r.Host != LocalAddr || r.Header.Get("Forwarded") != "" || r.Header.Get("X-Forwarded-For") != "" {
			return ""
		}
		return "development"
	}
	bearer := r.Header.Get("Authorization")
	if len(r.Header.Values("Authorization")) != 1 || !strings.HasPrefix(bearer, "Bearer ") || len(bearer) > 8192 ||
		len(bearer) == len("Bearer ") || strings.ContainsAny(bearer[len("Bearer "):], " \t\r\n,") {
		return ""
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, s.project+"/auth/v1/user", nil)
	if err != nil {
		return ""
	}
	req.Header.Set("apikey", s.publishable)
	req.Header.Set("Authorization", bearer)
	res, err := s.client.Do(req)
	if err != nil {
		return ""
	}
	defer res.Body.Close()
	var account struct {
		ID, Role  string
		Anonymous *bool `json:"is_anonymous"`
	}
	if res.StatusCode != http.StatusOK || !readResponse(res.Body, &account) ||
		account.Anonymous == nil || *account.Anonymous || account.Role != "authenticated" {
		return ""
	}
	return account.ID
}

// Bound spend per process, including churn across users. A distributed quota
// belongs at the gateway before opening this prototype to public signups.
func (s *service) allow(id string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if now := time.Now(); !now.Before(s.until) {
		s.until = now.Add(time.Minute)
		s.used = make(map[string]int)
		s.total = 0
	}
	if s.used[id] >= 6 || s.total >= 30 {
		return false
	}
	s.used[id]++
	s.total++
	return true
}

func (s *service) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	if r.URL.Path != Path {
		w.WriteHeader(404)
		return
	}
	if origin := r.Header.Get("Origin"); origin != "" {
		if s.local && (origin == "http://127.0.0.1:4317" || origin == "http://localhost:4317") {
			w.Header().Set("Vary", "Origin")
			w.Header().Set("Access-Control-Allow-Origin", origin)
			w.Header().Set("Access-Control-Allow-Methods", "POST")
			w.Header().Set("Access-Control-Allow-Headers", "Content-Type")
			if r.Method == http.MethodOptions {
				w.WriteHeader(204)
				return
			}
		} else if s.local || origin != "https://"+r.Host {
			w.WriteHeader(403)
			return
		}
	}
	if r.Method != http.MethodPost {
		w.Header().Set("Allow", "POST")
		w.WriteHeader(405)
		return
	}
	if s.key == "" || (!s.local && s.project == "") {
		w.WriteHeader(503)
		return
	}
	if kind, _, _ := mime.ParseMediaType(r.Header.Get("Content-Type")); kind != "application/json" {
		w.WriteHeader(415)
		return
	}
	facts, err := parse(http.MaxBytesReader(w, r.Body, maxRequestBytes))
	if err != nil {
		w.WriteHeader(400)
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), HandlerTimeout)
	defer cancel()
	authCtx, cancelAuth := context.WithTimeout(ctx, 8*time.Second)
	id := s.user(authCtx, r)
	cancelAuth()
	if id == "" {
		w.WriteHeader(401)
		return
	}
	if !s.allow(id) {
		w.WriteHeader(429)
		return
	}
	text, err := s.generate(ctx, facts)
	if err != nil {
		if err == errOutput {
			w.WriteHeader(422)
		} else {
			w.WriteHeader(502)
		}
		return
	}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]string{"summary": text, "model": Model})
}
