package summary

import (
	"strings"
	"testing"
)

const pulseJSON = `{"sampleCount":64,"entryBPM":80,"lowBPM":77,"averageBPM":110,"peakBPM":150,"endBPM":112,
"series":[[0,80],[60,150],[119,112]],"zoneCutoffs":[100.5,120,140,160],"zoneSeconds":[20,50,20,10,0],
"recoveryBPM":88,"recoverySeconds":60,"recentCount":3,"recentAverageBPM":102,"recentPeakBPM":155}`

func withPulse(pulse string) string {
	return strings.TrimSuffix(factsJSON, "}") + `,"heartRate":` + pulse + "}"
}

const pulseRecap = `Session overview
Your 02:00 steam room session lasted a second longer than your previous average.

Heart-rate response
Your pulse rose from 80 to 150 BPM by 01:00. Your average was 110 BPM. The last reading came down to 112.

Zones and load
Zone 2 accounted for 00:50 or 50% of the estimated 01:40 of coverage. A further 00:20 had no coverage. Only 00:10 was in Zone 4.

Cool-down
One minute after finishing you recorded 88 BPM, down 24 from the last reading.

Recovery and next session
Allow time to rest and drink water. Keep the next session similar so you can compare that first minute.`

func TestHostedHeartRate(t *testing.T) {
	const input = timingInput + `
64 readings in BPM. First 80, low 77, mean 110, peak 150, last 112. Peak minus first +70, last minus first +32.
Selected readings (elapsed mm:ss, BPM): (00:00, 80) (01:00, 150) (01:59, 112)
Zone boundaries in BPM (each starts the next zone): [100.5 120 140 160]. Estimated time from nearby samples only, 01:40 covered and 00:20 unknown.
Zone 1 00:20 (20.0% of covered time).
Zone 2 00:50 (50.0% of covered time).
Zone 3 00:20 (20.0% of covered time).
Zone 4 00:10 (10.0% of covered time).
Zone 5 00:00 (0.0% of covered time).
60 seconds after the session: 88 BPM (-24 from last reading).
Across 3 recent same-mode sessions, average of means 102 BPM and average peak 155 BPM. This session differs by +8 and -5 BPM respectively.`
	body := withPulse(pulseJSON)
	r := post(body + strings.Repeat(" ", maxRequestBytes-len(body)))
	r.Header.Set("Authorization", "Bearer session-fixture")
	result := reply{modelURL, 200, completed(outputText(pulseRecap))}
	serveWithInput(t, Hosted("fixture", project, publicFixture), r, 200, input, pulseRecap, reply{authURL, 200, verified}, result)

	for _, invalid := range []string{
		recap,
		strings.ReplaceAll(pulseRecap, "BPM", "beats"),
		strings.Replace(pulseRecap, "110", "1110", 1),
		strings.Replace(pulseRecap, "150", "151", 1),
	} {
		serveWithInput(t, Local("fixture"), post(body), 422, input, "", reply{modelURL, 200, completed(outputText(invalid))})
	}
}

func TestSparseHeartRate(t *testing.T) {
	const sample = `{"sampleCount":1,"entryBPM":85,"lowBPM":85,"averageBPM":85,"peakBPM":85,"endBPM":85,"series":[[83,85]]`
	for _, extra := range []string{"", `,"zoneCutoffs":[90],"zoneSeconds":[0,0]`} {
		f, err := parse(strings.NewReader(withPulse(sample + extra + "}")))
		if err != nil || !strings.Contains(f.input(), "(01:23, 85)") || strings.Contains(f.input(), "%") || !f.accepts(recap+"\nOne reading measured 85 bpm.") {
			t.Fatal("expected a single delayed reading without inferred zone percentages")
		}
	}
	serve(t, Local("fixture"), post(withPulse(sample+`,"zoneCutoffs":[90],"zoneSeconds":[1,0]}`)), 400)
}

func TestRejectInvalidHeartRate(t *testing.T) {
	for _, v := range []string{"null", "{}", "[]", "12", `"private"`} {
		serve(t, Local("fixture"), post(withPulse(v)), 400)
	}
	for _, tc := range []struct{ name, original, replacement string }{
		{"unknown nested field", "{", `{"name":"private",`},
		{"duplicate field", "{", `{"entryBPM":80,`},
		{"case alias", "entryBPM", "EntryBPM"},
		{"missing statistic", `"averageBPM":110,`, ""},
		{"empty", "64", "0"},
		{"too many samples", "64", "100001"},
		{"few samples", "64", "2"},
		{"low", "77", "19"},
		{"high", "150", "251"},
		{"mean outside range", "110", "151"},
		{"fractional bpm", "110", "110.5"},
		{"string bpm", "110", `"110"`},
		{"entry mismatch", "80", "81"},
		{"end mismatch", "112", "111"},
		{"series reading above peak", "[60,150]", "[60,151]"},
		{"null time", "[0,80]", "[null,80]"},
		{"negative time", "[0,80]", "[-1,80]"},
		{"out of order", "[0,80]", "[61,80]"},
		{"after session", "[119,112]", "[121,112]"},
		{"extra value", "[60,150]", "[60,150,12]"},
		{"missing value", "[60,150]", "[60]"},
		{"too many points", "[60,150]", strings.Repeat("[60,150],", 46) + "[60,150]"},
		{"no cutoffs", `"zoneCutoffs":[100.5,120,140,160],`, ""},
		{"negative cutoff", "100.5", "-1"},
		{"huge cutoff", "160", "301"},
		{"repeated cutoff", "100.5", "120"},
		{"unequal zones", "100.5,", ""},
		{"null time in zone", "50,20", "null,20"},
		{"negative time in zone", "50,20", "-1,20"},
		{"excess zone time", "50,20", "71,20"},
		{"overflow zone time", "50,20", "9223372036854775807,20"},
		{"missing recovery measurement", `"recoveryBPM":88,`, ""},
		{"missing recovery time", `"recoverySeconds":60,`, ""},
		{"invalid recovery", "88", "19"},
		{"late recovery", `"recoverySeconds":60`, `"recoverySeconds":181`},
		{"missing recent count", `"recentCount":3,`, ""},
		{"too many sessions", `"recentCount":3`, `"recentCount":6`},
		{"recent mean above peak", "102", "156"},
		{"null recent mean", "102", "null"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			body := withPulse(strings.Replace(pulseJSON, tc.original, tc.replacement, 1))
			serve(t, Local("fixture"), post(body), 400)
		})
	}
}
