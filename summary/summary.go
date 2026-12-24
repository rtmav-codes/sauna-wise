// Package summary accepts timing and bounded heart-rate facts, never a prompt or a journal.
package summary

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"regexp"
	"strings"
	"unicode"
	"unicode/utf8"
)

const Model = "gpt-5.4-mini"
const endpoint = "https://api.openai.com/v1/responses"
const instruction = `Write a substantial, personalized English recap, addressing the reader as you. Use the supplied facts only. Use plain text with short headings without punctuation on their own lines, paragraphs below them and blank lines between sections. No Markdown, links, angle brackets or tables. Include the exact session mode and duration in mm:ss as given. Aim for 350–600 words with rich data. Keep sparse recaps shorter while still using several sections.

Session overview
Explain duration relative to previous sessions of this mode. If available compare mean and peak heart rates with recent averages, accounting for differences in session length and the small sample size.

Heart-rate response
Include the exact average and peak numbers and the unit BPM whenever there are readings. Compare first observed BPM, low, average, peak and last reading with concrete deltas. The first observed value may be well after entry and is never a resting baseline. Describe the initial ramp, subsequent drift, plateaus and changes using elapsed times and rates from the series. This is a sample, so the peak may be absent from the trace. Do not infer trends from isolated readings or interpolate across gaps.

Zones and load
When there is coverage give the estimated duration and percentage of covered time for every supplied zone including zeroes. Without coverage do not estimate percentages. Explain coverage and gaps. Treat cutoffs as estimates and avoid setting zone targets. Discuss cardiovascular intensity and possible heat or cold stress in the context of the mode, time and measured response. Never infer body temperature, dehydration, diagnosis, safety, fitness or a clinical score. Do not assign unobserved stages.

Cool-down
If a recovery reading is supplied, distinguish the last session reading from the post-session reading, time and observed drop or rise. Distinguish this from a decline before the end. Never claim recovery from the peak alone.

Recovery and next session
Offer specific conservative hydration, rest and next-session steps tied to observed numbers. Avoid fluid doses, medical advice, pushing through symptoms, increasing exposure or chasing a higher pulse. State uncertainties clearly. If any data is missing, acknowledge the limitation briefly and omit unsupported analysis. If there is no pulse data, focus on timing comparisons and practical recovery and tracking suggestions without inventing physiology.`

type Facts struct {
	Mode    string `json:"mode"`
	Seconds *int   `json:"durationSeconds"`
	Average *int   `json:"previousAverageSeconds"`
	pulse   *heartRate
}

// Decode each exact field once. Decoder's default struct matching accepts
// case aliases and silently overwrites duplicate JSON keys.
func decodeObject(body io.Reader, fields map[string]any) bool {
	d := json.NewDecoder(body)
	if start, err := d.Token(); err != nil || start != json.Delim('{') {
		return false
	}
	for d.More() {
		name, err := d.Token()
		key, ok := name.(string)
		dst, allowed := fields[key]
		var raw json.RawMessage
		if err != nil || !ok || !allowed || d.Decode(&raw) != nil ||
			(key != "previousAverageSeconds" && string(raw) == "null") || json.Unmarshal(raw, dst) != nil {
			return false
		}
		delete(fields, key)
	}
	end, err := d.Token()
	return err == nil && end == json.Delim('}') && d.Decode(new(any)) == io.EOF
}

func parse(body io.Reader) (Facts, error) {
	var f Facts
	var pulse json.RawMessage
	invalid := errors.New("invalid session facts")
	if !decodeObject(body, map[string]any{
		"mode": &f.Mode, "durationSeconds": &f.Seconds, "previousAverageSeconds": &f.Average, "heartRate": &pulse,
	}) {
		return f, invalid
	}
	switch f.Mode {
	case "sauna", "steam room", "ice bath", "contrast":
	default:
		return f, invalid
	}
	valid := func(s *int) bool { return s != nil && *s >= 0 && *s <= 86400 }
	if !valid(f.Seconds) || (f.Average != nil && !valid(f.Average)) {
		return f, invalid
	}
	if pulse != nil {
		f.pulse = new(heartRate)
		if !f.pulse.decode(pulse, *f.Seconds) {
			return f, invalid
		}
	}
	return f, nil
}

func clock(s int) string { return fmt.Sprintf("%02d:%02d", s/60, s%60) }

func (f Facts) timing() string {
	start := "Your " + f.Mode + " session lasted " + clock(*f.Seconds) + ". It "
	if f.Average == nil {
		return start + "was your first recorded session in this mode."
	}
	delta := *f.Seconds - *f.Average
	if delta == 0 {
		return start + "matched your previous average."
	}
	rel := "longer"
	if delta < 0 {
		delta, rel = -delta, "shorter"
	}
	return start + "was " + clock(delta) + " " + rel + " than your previous average of " + clock(*f.Average) + "."
}

func (f Facts) input() string {
	if f.pulse == nil {
		return f.timing()
	}
	return f.timing() + "\n" + f.pulse.describe(*f.Seconds)
}

// Mirror the client plain-text and timing checks. This filters malformed
// responses and unsafe formatting without claiming to verify every inference.
func (f Facts) accepts(text string) bool {
	if len(text) < 160 || len(text) > 12000 || !utf8.ValidString(text) {
		return false
	}
	for _, r := range text {
		if (r != '\n' && unicode.IsControl(r)) || unicode.Is(unicode.Bidi_Control, r) {
			return false
		}
	}
	lower := strings.ToLower(text)
	for _, forbidden := range []string{"<", ">", "http:", "https:", "www.", "javascript:", "data:"} {
		if strings.Contains(lower, forbidden) {
			return false
		}
	}
	lines := 0
	for _, line := range strings.Split(text, "\n") {
		if strings.TrimSpace(line) != "" {
			lines++
		}
	}
	hasWord := func(word string) bool {
		return regexp.MustCompile(`\b` + regexp.QuoteMeta(word) + `\b`).MatchString(lower)
	}
	duration := regexp.MustCompile(`(?:^|[^\w:])` + clock(*f.Seconds) + `(?:$|[^\w:])`)
	if lines < 3 || !hasWord(f.Mode) || !duration.MatchString(lower) {
		return false
	}
	return f.pulse == nil || (hasWord("bpm") && hasWord(fmt.Sprint(f.pulse.average)) && hasWord(fmt.Sprint(f.pulse.peak)))
}

var errUpstream = errors.New("generation unavailable")
var errOutput = errors.New("unsuitable summary")

func readResponse(r io.Reader, value any) bool {
	const limit = 128 << 10
	data, err := io.ReadAll(io.LimitReader(r, limit+1))
	return err == nil && len(data) <= limit && json.Unmarshal(data, value) == nil
}

func (s *service) generate(ctx context.Context, facts Facts) (string, error) {
	body, err := json.Marshal(map[string]any{
		"model": Model, "instructions": instruction, "input": facts.input(),
		"store": false, "max_output_tokens": 2200, "reasoning": map[string]string{"effort": "none"},
	})
	if err != nil {
		return "", errUpstream
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(body))
	if err != nil {
		return "", errUpstream
	}
	req.Header.Set("Authorization", "Bearer "+s.key)
	req.Header.Set("Content-Type", "application/json")
	res, err := s.client.Do(req)
	if err != nil {
		return "", errUpstream
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return "", errUpstream
	}
	var payload struct {
		Status string
		Output []struct {
			Type, Role, Status string
			Content            []struct{ Type, Text string }
		}
	}
	if !readResponse(res.Body, &payload) || payload.Status != "completed" {
		return "", errUpstream
	}
	var result string
	for _, item := range payload.Output {
		if item.Type != "message" {
			continue
		}
		if item.Role != "assistant" || (item.Status != "" && item.Status != "completed") || result != "" ||
			len(item.Content) != 1 || item.Content[0].Type != "output_text" {
			return "", errOutput
		}
		result = strings.TrimSpace(item.Content[0].Text)
		if result == "" {
			return "", errOutput
		}
	}
	if !facts.accepts(result) {
		return "", errOutput
	}
	return result, nil
}
