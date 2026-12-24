package summary

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"testing"
	"time"
)

const (
	factsJSON   = `{"mode":"steam room","durationSeconds":120,"previousAverageSeconds":119}`
	timingInput = "Your steam room session lasted 02:00. It was 00:01 longer than your previous average of 01:59."
	recap       = `Session overview
Your steam room session lasted 02:00, one second longer than your previous average of 01:59.

Heart-rate response
There are no heart-rate measurements in this recap, so a change in intensity cannot be inferred from the extra second.

Recovery and next session
Take a break and drink water. To compare your next session, keep the duration similar and check that your watch is recording.`
	authURL  = "https://auth.invalid/auth/v1/user"
	modelURL = "https://api.openai.com/v1/responses"
)

func completed(parts string) string {
	return `{"status":"completed","output_text":"decoy","output":[
		{"type":"reasoning","content":[{"type":"output_text","text":"decoy"}]},
		{"type":"message","role":"assistant","status":"completed","content":[` + parts + `]}]}`
}

type reply struct {
	url    string
	status int
	body   string
}

func outputText(text string) string {
	data, _ := json.Marshal(" " + text + " ")
	return `{"type":"output_text","text":` + string(data) + "}"
}

var textPart = outputText(recap)
var generated = reply{modelURL, 200, completed(textPart)}

type roundTrip func(*http.Request) (*http.Response, error)

func (f roundTrip) RoundTrip(r *http.Request) (*http.Response, error) {
	if r.Body != nil {
		defer r.Body.Close()
	}
	return f(r)
}

func checkJSON(t *testing.T, body io.Reader, want map[string]any) {
	t.Helper()
	data, err := io.ReadAll(body)
	var got map[string]any
	if err != nil || json.Unmarshal(data, &got) != nil || !reflect.DeepEqual(got, want) {
		t.Fatalf("got %q, want %v", data, want)
	}
}

// Keep the handler's real client and redirect policy. Every outbound call must
// consume exactly one scripted reply in order, including on rejection paths.
func serve(t *testing.T, h http.Handler, r *http.Request, want int, replies ...reply) http.Header {
	t.Helper()
	return serveWithInput(t, h, r, want, timingInput, recap, replies...)
}

func serveWithInput(t *testing.T, h http.Handler, r *http.Request, want int, input, summary string, replies ...reply) http.Header {
	t.Helper()
	h.(*service).client.Transport = roundTrip(func(out *http.Request) (*http.Response, error) {
		if len(replies) == 0 || out.URL.String() != replies[0].url {
			t.Fatalf("unexpected %s %s", out.Method, out.URL)
		}
		next := replies[0]
		replies = replies[1:]
		if next.url == authURL {
			headers := http.Header{"Apikey": {publicFixture}, "Authorization": {r.Header.Get("Authorization")}}
			if out.Method != "GET" || out.Body != nil || !reflect.DeepEqual(out.Header, headers) {
				t.Fatal("unexpected auth request")
			}
		} else {
			headers := http.Header{"Authorization": {"Bearer fixture"}, "Content-Type": {"application/json"}}
			if out.Method != "POST" || !reflect.DeepEqual(out.Header, headers) {
				t.Fatal("unexpected Responses request")
			}
			if deadline, ok := out.Context().Deadline(); !ok || time.Until(deadline) < 45*time.Second || time.Until(deadline) > time.Minute {
				t.Fatal("missing or insufficient Responses deadline")
			}
			checkJSON(t, out.Body, map[string]any{
				"model": "gpt-5.4-mini", "instructions": instruction, "store": false,
				"max_output_tokens": float64(2200), "reasoning": map[string]any{"effort": "none"},
				"input": input,
			})
		}
		if next.status == 0 {
			return nil, io.ErrUnexpectedEOF
		}
		res := &http.Response{StatusCode: next.status, Body: io.NopCloser(strings.NewReader(next.body))}
		if next.status == 307 {
			res.Header = http.Header{"Location": {"https://redirect.invalid/"}}
		}
		return res, nil
	})
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	if w.Code != want || len(replies) != 0 {
		t.Fatalf("got HTTP %d, want %d, %d unused replies", w.Code, want, len(replies))
	}
	if w.Header().Get("Cache-Control") != "no-store" || w.Header().Get("X-Content-Type-Options") != "nosniff" {
		t.Fatal("missing response safeguards")
	}
	if want == 200 {
		if w.Header().Get("Content-Type") != "application/json" {
			t.Fatal("expected JSON")
		}
		checkJSON(t, w.Body, map[string]any{"summary": summary, "model": "gpt-5.4-mini"})
	} else if w.Body.Len() != 0 {
		t.Fatal("unexpected response body")
	}
	return w.Header()
}

func TestTimingFacts(t *testing.T) {
	for body, want := range map[string]string{
		`{"mode":"sauna","durationSeconds":0,"previousAverageSeconds":null}`:   "Your sauna session lasted 00:00. It was your first recorded session in this mode.",
		`{"mode":"contrast","durationSeconds":86400}`:                          "Your contrast session lasted 1440:00. It was your first recorded session in this mode.",
		`{"mode":"ice bath","durationSeconds":59,"previousAverageSeconds":60}`: "Your ice bath session lasted 00:59. It was 00:01 shorter than your previous average of 01:00.",
		`{"mode":"sauna","durationSeconds":0,"previousAverageSeconds":0}`:      "Your sauna session lasted 00:00. It matched your previous average.",
	} {
		f, err := parse(strings.NewReader(body))
		if err != nil || f.input() != want {
			t.Errorf("wrong timing facts for %s, want %q", body, want)
		}
	}
}

func TestMarkdownPrompt(t *testing.T) {
	for _, want := range []string{
		"350–600 words", "Markdown", "**bold**", `"- " bullets`, "physiological takeaways", "actionable callouts",
		"## Overview", "## Heart Rate & Zones", "## Recovery & Strain", "## Thermal Strain",
		"## Hydration & Electrolytes", "## Hypertrophy Guardrails", "## Next Session",
		"No HTML", "Never name a model, vendor or AI provider",
	} {
		if !strings.Contains(instruction, want) {
			t.Errorf("missing prompt guidance %q", want)
		}
	}
	if strings.Contains(instruction, "No Markdown") || providerMention.MatchString(instruction) {
		t.Error("prompt conflicts with the recap format or names a provider")
	}
}

func TestMarkdownSummary(t *testing.T) {
	const text = `## Overview
Your **steam room** session lasted **02:00**, a second longer than your previous average of 01:59.

## Heart Rate & Zones
- Your average was **110 BPM** and your peak was **150 BPM**.
- Zone 2 accounted for **50%** of the *covered* time.

## Next Session
- **Leave time to rest** after your session.`
	body := withPulse(pulseJSON)
	f, err := parse(strings.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	// The HTTP response must preserve Markdown exactly, including line breaks.
	serveWithInput(t, Local("fixture"), post(body), 200, f.input(), text, reply{modelURL, 200, completed(outputText(text))})
	for name, invalid := range map[string]string{
		"wrong time":        strings.Replace(text, "**02:00**", "**02:01**", 1),
		"wrong peak":        strings.Replace(text, "**150 BPM**", "**151 BPM**", 1),
		"partial time":      strings.Replace(text, "**02:00**", "1**02:00**", 1),
		"partial average":   strings.Replace(text, "**110 BPM**", "**110**0 BPM", 1),
		"HTML in heading":   text + "\n## <svg onload=alert(1)>",
		"HTML in emphasis":  text + "\n- **<img src=x onerror=alert(1)>**",
		"encoded HTML":      text + "\n- &lt;script&gt;alert(1)&lt;/script&gt;",
		"image":             text + "\n- ![image](//example.invalid)",
		"script link":       text + "\n- [more](JaVaScRiPt:alert(1))",
		"reference link":    text + "\n- [more][id]\n[id]: /example",
		"split provider":    text + "\n- Open**AI**",
		"split model":       text + "\n- *Gem*ma",
		"split temperature": text + "\n- Your **core** body *temperature* rose.",
	} {
		t.Run(name, func(t *testing.T) {
			serveWithInput(t, Local("fixture"), post(body), 422, f.input(), "", reply{modelURL, 200, completed(outputText(invalid))})
		})
	}
}

func TestGenerationFailures(t *testing.T) {
	const refusal = `{"type":"refusal","refusal":"private"}`
	const blank = `{"type":"output_text","text":" "}`
	for _, tc := range []struct {
		name string
		code int
		body string
		want int
	}{
		{"transport", 0, "", 502},
		{"redirect", 307, "", 502},
		{"provider error", 429, generated.body, 502},
		{"malformed", 200, "{", 502},
		{"trailing", 200, generated.body + "{}", 502},
		{"oversized", 200, generated.body + strings.Repeat(" ", 128<<10), 502},
		{"incomplete", 200, strings.Replace(generated.body, "completed", "incomplete", 1), 502},
		{"wrong role", 200, strings.Replace(generated.body, "assistant", "user", 1), 422},
		{"partial message", 200, strings.Replace(generated.body, `"status":"completed","content"`, `"status":"incomplete","content"`, 1), 422},
		{"no text", 200, completed(""), 422},
		{"refusal", 200, completed(refusal), 422},
		{"mixed refusal", 200, completed(textPart + "," + refusal), 422},
		{"multiple parts", 200, completed(textPart + "," + textPart), 422},
		{"blank", 200, completed(blank), 422},
		{"leading blank", 200, completed(blank + "," + textPart), 422},
		{"missing mode", 200, completed(strings.Replace(textPart, "steam room ", "", 1)), 422},
		{"wrong time", 200, completed(strings.Replace(textPart, "02:00", "02:01", 1)), 422},
		{"partial time", 200, completed(strings.Replace(textPart, "02:00", "102:00", 1)), 422},
		{"nested time", 200, completed(strings.Replace(textPart, "02:00", "00:02:00", 1)), 422},
		{"partial mode", 200, completed(strings.Replace(textPart, "steam room", "steam rooms", 1)), 422},
		{"sentence only", 200, completed(outputText(timingInput)), 422},
		{"unstructured", 200, completed(outputText(strings.ReplaceAll(recap, "\n", " "))), 422},
		{"over byte limit", 200, completed(outputText(recap + strings.Repeat("é", 6000))), 422},
		{"markup", 200, completed(outputText(recap + "<script>")), 422},
		{"URL", 200, completed(outputText(recap + " HTTPS://example.invalid")), 422},
		{"control", 200, completed(outputText(recap + "\x00")), 422},
		{"bidi", 200, completed(outputText(recap + "\u202e")), 422},
	} {
		t.Run(tc.name, func(t *testing.T) {
			serve(t, Local("fixture"), post(factsJSON), tc.want, reply{modelURL, tc.code, tc.body})
		})
	}
}
