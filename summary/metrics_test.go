package summary

import (
	"strings"
	"testing"
)

const cooldownJSON = `{"peakBPM":150,"tenMinuteBPM":98,"tenMinuteSeconds":589,"thirtyMinuteBPM":81,"thirtyMinuteSeconds":1794,"dropBPM":69}`
const metricsJSON = `{"humidityPct":15,"strainIndex":26,"strainLabel":"high","estimatedFluidML":311,"electrolyteTier":"moderate",
"workoutCategory":"traditional_strength","minutesSinceWorkout":90,"hypertrophyAlert":1,"transitionLagSeconds":72,"endingModality":"warm_rest",
"respiratoryRate":18.5,"skinTemperatureDeltaC":-0.2,"thermalComfort":4,"sleepQuality":5,"soreness":2,"moodEnergy":3}`

func withMetrics(mode, metrics string) string {
	return `{"mode":"` + mode + `","durationSeconds":1200,"metrics":` + metrics + `}`
}

func withRecovery(recovery string) string {
	return strings.TrimSuffix(withPulse(pulseJSON), "}") + `,"recovery":` + recovery + `}`
}

func TestThermalSummary(t *testing.T) {
	body := strings.TrimSuffix(withMetrics("contrast", metricsJSON), "}") +
		`,"heartRate":` + pulseJSON + `,"recovery":` + cooldownJSON + `}`
	f, err := parse(strings.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	const want = `Cooldown at 09:49 after exposure measured 98 BPM (-52 from peak, -14 from last session reading).
Cooldown at 29:54 after exposure measured 81 BPM (-69 from peak, -31 from last session reading).
Heat model uses 15% humidity, which may be a modality default.
Estimated environmental strain index 26.
Estimated strain level is high.
Estimated fluid loss 311 mL. This is a model estimate only.
Electrolyte guidance tier is moderate.
Workout category traditional strength ended 90 minutes before exposure. Hypertrophy alert flagged.
Total transition time outside exposure was 01:12.
Contrast ended with warm rest.
Respiratory rate around exposure was 18.5 breaths/min.
Relative sleeping wrist skin temperature trend -0.20°C versus baseline.
Thermal comfort 4/5 from strained to euphoric.
Next-day ratings were sleep quality 5/5, soreness 2/5 and mood/energy 3/5.`
	if !strings.HasSuffix(f.input(), want) {
		t.Errorf("missing thermal context in %q", f.input())
	}
	for _, phrase := range []string{"autonomic rebound", "inhibit sweat evaporation", "electrolyte guidance", "hypertrophy alert",
		"thermogenesis", "readiness", "relative skin trend", "never as a core temperature", "extreme shivering"} {
		if !strings.Contains(instruction, phrase) {
			t.Errorf("missing guidance about %q", phrase)
		}
	}
	const result = `Overview
Your contrast session lasted 20:00 with a mean of 110 BPM and a peak of 150 BPM.

Cool-down
At 29:54 after exposure your pulse was 81 BPM. This is a drop of 69 BPM from the peak and 31 BPM from the final session reading.`
	serveWithInput(t, Local("fixture"), post(body), 200, f.input(), result, reply{modelURL, 200, completed(outputText(result))})
	for _, name := range []string{"OpenAI", "open ai", "Gemma", "GPT-5.4", "Claude"} {
		if f.accepts(result + "\n" + name) {
			t.Errorf("accepted provider or model name %q", name)
		}
	}
	if f.accepts(result + "\nYour wrist indicates a drop in core body temperature.") {
		t.Error("accepted unsupported temperature inference")
	}
}

func TestOptionalMetrics(t *testing.T) {
	for _, tc := range []struct{ mode, value, contains string }{
		{"sauna", `{"manualAverageBPM":100}`, "Manually logged mean of 100 BPM"},
		{"steam room", `{"humidityPct":95,"thermalComfort":1}`, "95% humidity"},
		{"contrast", `{"endingModality":"cold","transitionLagSeconds":0}`, "Contrast ended with cold"},
		{"contrast", `{"endingModality":"heat"}`, "Contrast ended with heat"},
		{"ice bath", `{"humidityPct":100,"estimatedFluidML":0,"electrolyteTier":"none"}`, "Estimated fluid loss 0 mL"},
		{"sauna", `{"workoutCategory":"functional_strength","minutesSinceWorkout":0,"hypertrophyAlert":0}`, "functional strength"},
		{"contrast", `{"workoutCategory":"core","minutesSinceWorkout":1,"hypertrophyAlert":1}`, "Hypertrophy alert flagged"},
		{"ice bath", `{"workoutCategory":"hiit","minutesSinceWorkout":240,"hypertrophyAlert":1}`, "240 minutes"},
	} {
		f, err := parse(strings.NewReader(withMetrics(tc.mode, tc.value)))
		if err != nil || !strings.Contains(f.input(), tc.contains) {
			t.Errorf("expected %q for %s", tc.contains, tc.value)
		} else if (tc.mode == "sauna" && strings.Contains(f.input(), "alert flagged")) ||
			(tc.mode == "ice bath" && strings.Contains(f.input(), "humidity")) {
			t.Errorf("unexpected guidance for %s", tc.mode)
		}
	}
	f, err := parse(strings.NewReader(withMetrics("steam room", `{"manualAverageBPM":105}`)))
	if err != nil {
		t.Fatal(err)
	}
	text := strings.Replace(recap, "02:00", "20:00", 1)
	if f.accepts(text) || f.accepts(text+"\nMean 95 BPM.") || !f.accepts(text+"\nMean 105 BPM.") {
		t.Error("manual average must match")
	}
}

func TestRejectUnsafeMetrics(t *testing.T) {
	for _, invalid := range []string{
		`null`, `{}`, `[]`, `{"venueName":"private"}`, `{"notes":"private"}`, `{"moodTag":"private"}`,
		`{"humidityPct":0,"humidityPct":50}`, `{"HumidityPct":10}`, `{"humidityPct":null}`, `{"humidityPct":-1}`, `{"humidityPct":101}`,
		`{"strainIndex":10001}`, `{"strainIndex":-1}`, `{"strainLabel":"anything"}`,
		`{"estimatedFluidML":50001}`, `{"estimatedFluidML":-1}`, `{"electrolyteTier":"high"}`,
		`{"workoutCategory":"core"}`, `{"minutesSinceWorkout":12}`, `{"hypertrophyAlert":1}`,
		`{"workoutCategory":"swimming","minutesSinceWorkout":100,"hypertrophyAlert":1}`,
		`{"workoutCategory":"hiit","minutesSinceWorkout":241,"hypertrophyAlert":1}`,
		`{"workoutCategory":"hiit","minutesSinceWorkout":-1,"hypertrophyAlert":1}`,
		`{"workoutCategory":"core","minutesSinceWorkout":1,"hypertrophyAlert":0}`,
		`{"workoutCategory":"core","minutesSinceWorkout":1,"hypertrophyAlert":true}`,
		`{"transitionLagSeconds":-1}`, `{"transitionLagSeconds":86401}`, `{"endingModality":"sauna"}`,
		`{"respiratoryRate":0}`, `{"respiratoryRate":100.01}`, `{"skinTemperatureDeltaC":11}`, `{"skinTemperatureDeltaC":-10.1}`,
		`{"wristTemperature":31}`, `{"manualAverageBPM":19}`, `{"manualAverageBPM":251}`,
		`{"thermalComfort":0}`, `{"thermalComfort":6}`, `{"thermalComfort":2.5}`, `{"thermalComfort":"5"}`,
		`{"sleepQuality":5,"soreness":2}`, `{"sleepQuality":6,"soreness":2,"moodEnergy":3}`,
		`{"sleepQuality":5,"soreness":0,"moodEnergy":3}`, `{"sleepQuality":5,"soreness":2,"moodEnergy":6}`,
	} {
		serve(t, Local("fixture"), post(withMetrics("contrast", invalid)), 400)
	}
	for _, bad := range []string{
		withMetrics("ice bath", `{"endingModality":"cold"}`),
		withMetrics("sauna", `{"transitionLagSeconds":0}`),
		withMetrics("steam room", `{"workoutCategory":"traditional_strength","minutesSinceWorkout":15,"hypertrophyAlert":1}`),
		strings.TrimSuffix(withPulse(pulseJSON), "}") + `,"metrics":{"manualAverageBPM":80}}`,
	} {
		serve(t, Local("fixture"), post(bad), 400)
	}
}

func TestCooldownSamples(t *testing.T) {
	for _, tc := range []struct{ recovery, contains string }{
		{`{"peakBPM":150,"tenMinuteBPM":151,"tenMinuteSeconds":600,"dropBPM":-1}`, "151 BPM (+1 from peak"},
		{`{"peakBPM":150,"thirtyMinuteBPM":65,"thirtyMinuteSeconds":1800,"dropBPM":85}`, "at 30:00 after exposure"},
	} {
		f, err := parse(strings.NewReader(withRecovery(tc.recovery)))
		if err != nil || !strings.Contains(f.input(), tc.contains) {
			t.Errorf("expected %q for %s", tc.contains, tc.recovery)
		}
	}
	serve(t, Local("fixture"), post(strings.TrimSuffix(factsJSON, "}")+`,"recovery":`+cooldownJSON+"}"), 400)
	for _, edit := range [][2]string{
		{"{", `{"notes":"private",`}, {"{", `{"peakBPM":150,`}, {"tenMinuteBPM", "TenMinuteBPM"},
		{"150", "151"}, {"98", "19"}, {"81", "251"}, {"589", "299"}, {"589", "1200"}, {"1794", "1199"}, {"1794", "1801"},
		{"69", "52"}, {"69", "null"}, {`"tenMinuteBPM":98,`, ""}, {`"thirtyMinuteSeconds":1794,`, ""},
	} {
		serve(t, Local("fixture"), post(withRecovery(strings.Replace(cooldownJSON, edit[0], edit[1], 1))), 400)
	}
}
