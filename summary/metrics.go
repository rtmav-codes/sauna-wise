package summary

import (
	"bytes"
	"fmt"
	"slices"
	"strings"
)

// Keep fields optional so timing-only and pulse-only clients can use the same
// endpoint. No venue, mood or workout text is accepted outside closed enums.
type thermalMetrics struct {
	humidity, strainIndex, fluidML, manualAverage *int
	strainLabel, electrolyteTier                  *string
	workoutCategory                               *string
	minutesSinceWorkout, alert                    *int
	transitionLag                                 *int
	ending                                        *string
	respiratoryRate, skinDelta                    *float64
	comfort, sleep, soreness, mood                *int
}

func (m *thermalMetrics) decode(raw []byte, mode string, hasPulse bool) bool {
	fields := map[string]any{
		"humidityPct": &m.humidity, "strainIndex": &m.strainIndex, "strainLabel": &m.strainLabel,
		"estimatedFluidML": &m.fluidML, "electrolyteTier": &m.electrolyteTier,
		"workoutCategory": &m.workoutCategory, "minutesSinceWorkout": &m.minutesSinceWorkout,
		"hypertrophyAlert": &m.alert, "transitionLagSeconds": &m.transitionLag, "endingModality": &m.ending,
		"respiratoryRate": &m.respiratoryRate, "skinTemperatureDeltaC": &m.skinDelta,
		"manualAverageBPM": &m.manualAverage, "thermalComfort": &m.comfort,
		"sleepQuality": &m.sleep, "soreness": &m.soreness, "moodEnergy": &m.mood,
	}
	total := len(fields)
	if !decodeObject(bytes.NewReader(raw), fields) || len(fields) == total {
		return false
	}
	if !inBounds(m.humidity, 0, 100) || !inBounds(m.strainIndex, 0, 10000) || !inBounds(m.fluidML, 0, 50000) ||
		!inBounds(m.respiratoryRate, 1, 100) || !inBounds(m.skinDelta, -10, 10) ||
		!inBounds(m.manualAverage, 20, 250) || (hasPulse && m.manualAverage != nil) ||
		!inBounds(m.comfort, 1, 5) || !inBounds(m.sleep, 1, 5) || !inBounds(m.soreness, 1, 5) || !inBounds(m.mood, 1, 5) {
		return false
	}
	if m.strainLabel != nil && !slices.Contains([]string{"light", "moderate", "high"}, *m.strainLabel) {
		return false
	}
	if m.electrolyteTier != nil && !slices.Contains([]string{"none", "light", "moderate", "heavy"}, *m.electrolyteTier) {
		return false
	}
	if m.transitionLag != nil || m.ending != nil {
		if mode != "contrast" || !inBounds(m.transitionLag, 0, 86400) ||
			(m.ending != nil && !slices.Contains([]string{"cold", "heat", "warm_rest"}, *m.ending)) {
			return false
		}
	}
	if m.workoutCategory != nil || m.minutesSinceWorkout != nil || m.alert != nil {
		if m.workoutCategory == nil || !slices.Contains([]string{"traditional_strength", "functional_strength", "core", "hiit"}, *m.workoutCategory) ||
			m.minutesSinceWorkout == nil || !inBounds(m.minutesSinceWorkout, 0, 240) ||
			m.alert == nil || !inBounds(m.alert, 0, 1) || (*m.alert == 1) != (mode == "ice bath" || mode == "contrast") {
			return false
		}
	}
	return (m.sleep == nil && m.soreness == nil && m.mood == nil) || (m.sleep != nil && m.soreness != nil && m.mood != nil)
}

func inBounds[T int | float64](v *T, low, high T) bool {
	return v == nil || (*v >= low && *v <= high)
}

func (m *thermalMetrics) describe(mode string) string {
	var b strings.Builder
	if m.manualAverage != nil {
		fmt.Fprintf(&b, "\nManually logged mean of %d BPM. No measured trace.", *m.manualAverage)
	}
	if m.humidity != nil && mode != "ice bath" {
		fmt.Fprintf(&b, "\nHeat model uses %d%% humidity, which may be a modality default.", *m.humidity)
	}
	if m.strainIndex != nil {
		fmt.Fprintf(&b, "\nEstimated environmental strain index %d.", *m.strainIndex)
	}
	if m.strainLabel != nil {
		fmt.Fprintf(&b, "\nEstimated strain level is %s.", *m.strainLabel)
	}
	if m.fluidML != nil {
		fmt.Fprintf(&b, "\nEstimated fluid loss %d mL. This is a model estimate only.", *m.fluidML)
	}
	if m.electrolyteTier != nil {
		fmt.Fprintf(&b, "\nElectrolyte guidance tier is %s.", *m.electrolyteTier)
	}
	if m.workoutCategory != nil {
		fmt.Fprintf(&b, "\nWorkout category %s ended %d minutes before exposure.",
			strings.ReplaceAll(*m.workoutCategory, "_", " "), *m.minutesSinceWorkout)
		if *m.alert == 1 {
			b.WriteString(" Hypertrophy alert flagged.")
		}
	}
	if m.transitionLag != nil {
		fmt.Fprintf(&b, "\nTotal transition time outside exposure was %s.", clock(*m.transitionLag))
	}
	if m.ending != nil {
		fmt.Fprintf(&b, "\nContrast ended with %s.", strings.ReplaceAll(*m.ending, "_", " "))
	}
	if m.respiratoryRate != nil {
		fmt.Fprintf(&b, "\nRespiratory rate around exposure was %.1f breaths/min.", *m.respiratoryRate)
	}
	if m.skinDelta != nil {
		fmt.Fprintf(&b, "\nRelative sleeping wrist skin temperature trend %+.2f°C versus baseline.", *m.skinDelta)
	}
	if m.comfort != nil {
		fmt.Fprintf(&b, "\nThermal comfort %d/5 from strained to euphoric.", *m.comfort)
	}
	if m.sleep != nil {
		fmt.Fprintf(&b, "\nNext-day ratings were sleep quality %d/5, soreness %d/5 and mood/energy %d/5.", *m.sleep, *m.soreness, *m.mood)
	}
	return b.String()
}
