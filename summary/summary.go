// Package summary accepts three timing facts, never a prompt or a journal.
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
)

const Model = "gpt-5.4-mini"
const endpoint = "https://api.openai.com/v1/responses"
const instruction = "Join the two supplied facts into one short English sentence. Keep the mode, every mm:ss time in order, and the comparison verbatim. Use only the provided words and connecting words like which, and, or it. Return only the sentence. No advice, health claims, or formatting."

type Facts struct {
	Mode    string `json:"mode"`
	Seconds *int   `json:"durationSeconds"`
	Average *int   `json:"previousAverageSeconds"`
}

func parse(body io.Reader) (Facts, error) {
	var f Facts
	d := json.NewDecoder(body)
	invalid := errors.New("invalid timing facts")
	// Decode each exact field once. Decoder's default struct matching accepts
	// case aliases and silently overwrites duplicate JSON keys.
	fields := map[string]any{"mode": &f.Mode, "durationSeconds": &f.Seconds, "previousAverageSeconds": &f.Average}
	if start, err := d.Token(); err != nil || start != json.Delim('{') {
		return f, invalid
	}
	for d.More() {
		name, err := d.Token()
		key, ok := name.(string)
		dst, allowed := fields[key]
		if err != nil || !ok || !allowed || d.Decode(dst) != nil {
			return f, invalid
		}
		delete(fields, key)
	}
	if end, err := d.Token(); err != nil || end != json.Delim('}') || d.Decode(new(any)) != io.EOF {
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
	return f, nil
}

func clock(s int) string { return fmt.Sprintf("%02d:%02d", s/60, s%60) }

func (f Facts) input() string {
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

var (
	sentence   = regexp.MustCompile(`^[a-zA-Z][a-zA-Z0-9 ,:]*\.?$`)
	comparison = regexp.MustCompile(`[0-9:]+|\b(first|matched|longer|shorter|average)\b`)
	word       = regexp.MustCompile(`[a-z]+`)
)

// Enforce the same ordering and vocabulary limits as the device. An unsuitable
// generation is discarded, leaving the client's original calculated result.
func (f Facts) accepts(text string) bool {
	lower, input := strings.ToLower(text), strings.ToLower(f.input())
	tokens := func(s string) string { return strings.Join(comparison.FindAllString(s, -1), " ") }
	if len(text) > 200 || !sentence.MatchString(text) || !strings.Contains(lower, f.Mode) || tokens(lower) != tokens(input) {
		return false
	}
	allowed := make(map[string]bool)
	for _, w := range word.FindAllString(input+" a an the and as at for with in which you completed lasting marking making", -1) {
		allowed[w] = true
	}
	for _, w := range word.FindAllString(lower, -1) {
		if !allowed[w] {
			return false
		}
	}
	return true
}

var errUpstream = errors.New("generation unavailable")
var errOutput = errors.New("unsuitable summary")

func readResponse(r io.Reader, value any) bool {
	const limit = 64 << 10
	data, err := io.ReadAll(io.LimitReader(r, limit+1))
	return err == nil && len(data) <= limit && json.Unmarshal(data, value) == nil
}

func (s *service) generate(ctx context.Context, facts Facts) (string, error) {
	body, err := json.Marshal(map[string]any{
		"model": Model, "instructions": instruction, "input": facts.input(),
		"store": false, "max_output_tokens": 96, "reasoning": map[string]string{"effort": "none"},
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
