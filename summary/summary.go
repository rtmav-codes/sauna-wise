// Package summary accepts bounded session facts, never a prompt or a journal.
package summary

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"html"
	"io"
	"net/http"
	"regexp"
	"strings"
	"unicode"
	"unicode/utf8"
)

const Model = "gpt-5.4-mini"
const endpoint = "https://api.openai.com/v1/responses"
const instruction = `Write a personalized English recap, addressing the reader as you. Use the supplied facts only. Aim for 350–600 words of thorough analysis with rich data. Keep sparse recaps shorter while still using several sections. Never name a model, vendor or AI provider.

Use Markdown. Start with ## Overview and finish with ## Next Session. Use the relevant headings below on their own lines, omitting unsupported sections. Separate sections with blank lines. Write short, scannable paragraphs and use "- " bullets for comparisons and action steps, one per line. Use **bold** sparingly for the most important numbers with units, physiological takeaways and actionable callouts. Keep the full mode, each clock value and each number intact. No HTML, angle brackets, links, images, tables or code fences.

## Overview
Include the exact session mode and duration in mm:ss as given. Explain duration relative to previous sessions of this mode. If available compare mean and peak heart rates with recent averages, accounting for differences in session length and the small sample size.

## Heart Rate & Zones
Include the exact average and peak numbers and the unit BPM whenever supplied. A manual average has no trace or peak. With readings compare first observed BPM, low, average, peak and last reading with concrete deltas. The first observed value may be well after entry and is never a resting baseline. Describe the initial ramp, subsequent drift, plateaus and changes using elapsed times and rates from the series. This is a sample, so the peak may be absent from the trace. Do not infer trends from isolated readings or interpolate across gaps.

When there is coverage give the estimated duration and percentage of covered time for every supplied zone including zeroes. Without coverage do not estimate percentages. Explain coverage and gaps. Treat cutoffs as estimates and avoid setting zone targets. Discuss cardiovascular intensity and possible heat or cold stress in the context of the mode, time and measured response. Never infer body temperature, dehydration, diagnosis, safety, fitness or a clinical score. Do not assign unobserved stages.

## Recovery & Strain
For heart rate recovery (HRR), compare post-session readings near 10 and 30 minutes with peak and final BPM using actual sample times. Separate an earlier decline during exposure from a cooldown drop or rise. A decline may be consistent with autonomic rebound but cannot establish it, fitness or a return to baseline. Never claim recovery from the peak alone.

## Thermal Strain
When available relate the estimated environmental strain index to duration, cardiovascular response and conditions. Humid steam can inhibit sweat evaporation and raise strain even when modeled sweat loss is lower than in dry heat. Describe respiratory rate only as a sample around the session. Never attribute it to a particular stage. Describe sleeping wrist temperature only as a relative skin trend versus baseline, never as a core temperature, safety limit or direct result of this session. Omit all discussion of internal temperature.

If given, separate contrast transition time from exposure. A cold finish may prolong sympathetic activation and thermogenesis. A heat or warm rest finish may favor relaxation and sleep. Frame these as possibilities.

## Hydration & Electrolytes
Treat fluid loss as a rough estimate with individual variation. Tailor fluid and electrolyte guidance to the tier, with more emphasis on hydration and dietary sodium for heavy losses in dry sauna. Avoid assuming substantial sweat loss from cold immersion.

## Hypertrophy Guardrails
Include this section only when the hypertrophy alert is flagged. Explain that regularly immersing in cold water soon after lifting may blunt muscle growth and strength gains. Give the interval and make this conditional on resistance work, especially for HIIT or core training. Four hours is a contextual flag, never an established biological cutoff.

## Next Session
Use thermal comfort and next-day readiness as subjective context. Higher soreness means more soreness. Avoid inferring cause or adaptation from a single session. Offer specific conservative hydration, rest and next-session steps tied to observed numbers. Avoid fluid or sodium doses, medical advice, pushing through symptoms, increasing exposure or chasing a higher pulse. If discussing safety, emphasize personal time and heart-rate limits and stopping for dizziness, nausea or extreme shivering. State uncertainties clearly. If any data is missing, acknowledge the limitation briefly and omit unsupported analysis. If there is no pulse data, focus on timing comparisons and practical recovery and tracking suggestions without inventing physiology.`

type Facts struct {
	Mode     string `json:"mode"`
	Seconds  *int   `json:"durationSeconds"`
	Average  *int   `json:"previousAverageSeconds"`
	pulse    *heartRate
	recovery *heartRateRecovery
	metrics  *thermalMetrics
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
	var pulse, recovery, metrics json.RawMessage
	invalid := errors.New("invalid session facts")
	if !decodeObject(body, map[string]any{
		"mode": &f.Mode, "durationSeconds": &f.Seconds, "previousAverageSeconds": &f.Average, "heartRate": &pulse,
		"recovery": &recovery, "metrics": &metrics,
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
	if recovery != nil {
		f.recovery = new(heartRateRecovery)
		if f.pulse == nil || !f.recovery.decode(recovery, f.pulse.peak) {
			return f, invalid
		}
	}
	if metrics != nil {
		f.metrics = new(thermalMetrics)
		if !f.metrics.decode(metrics, f.Mode, f.pulse != nil) {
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
	input := f.timing()
	if f.pulse != nil {
		input += "\n" + f.pulse.describe(*f.Seconds)
	}
	if f.recovery != nil {
		input += f.recovery.describe(f.pulse.end)
	}
	if f.metrics != nil {
		input += f.metrics.describe(f.Mode)
	}
	return input
}

var providerMention = regexp.MustCompile(`(?i)\b(?:open[ -]*ai|gemma|gpt|chat[ -]*gpt|anthropic|claude|gemini|deepseek|llama|mistral)(?:\b|[0-9])`)
var internalTemperature = regexp.MustCompile(`(?i)\b(?:core|internal)[\s-]+(?:body[\s-]+)?temp(?:erature)?s?\b`)
var unsafeMarkup = regexp.MustCompile(`(?i)[<>]|https?:|www\.|javascript:|data:|\]\s*[\[(:]`)
var inlineMarkers = strings.NewReplacer("*", "", "_", "", "`", "")

// Preserve Markdown verbatim, but also check a normalized copy. Inline
// formatting can hide a forbidden phrase or change a number's boundaries.
func (f Facts) accepts(text string) bool {
	if len(text) < 160 || len(text) > 12000 || !utf8.ValidString(text) {
		return false
	}
	plain := inlineMarkers.Replace(html.UnescapeString(text))
	return f.validSummary(text) && (plain == text || f.validSummary(plain))
}

func (f Facts) validSummary(text string) bool {
	if unsafeMarkup.MatchString(text) || providerMention.MatchString(text) || internalTemperature.MatchString(text) {
		return false
	}
	for _, r := range text {
		if (r != '\n' && unicode.IsControl(r)) || unicode.Is(unicode.Bidi_Control, r) {
			return false
		}
	}
	lower := strings.ToLower(text)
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
	if f.metrics != nil && f.metrics.manualAverage != nil {
		return hasWord("bpm") && hasWord(fmt.Sprint(*f.metrics.manualAverage))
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
