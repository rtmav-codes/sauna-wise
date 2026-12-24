package summary

import (
	"bytes"
	"fmt"
	"strings"
)

// Keep elapsed seconds only. Array entries are pointers so a JSON null cannot
// silently turn into a valid zero-second reading or zone.
type heartRate struct {
	sampleCount, entry, low, average, peak, end int
	series                                      [][]*int
	cutoffs                                     []float64
	zoneSeconds                                 []*int
	covered                                     int
	recovery, recoverySeconds                   *int
	recentAverage, recentPeak, recentCount      *int
}

func (h *heartRate) decode(raw []byte, duration int) bool {
	if !decodeObject(bytes.NewReader(raw), map[string]any{
		"sampleCount": &h.sampleCount, "entryBPM": &h.entry, "lowBPM": &h.low,
		"averageBPM": &h.average, "peakBPM": &h.peak, "endBPM": &h.end,
		"series": &h.series, "zoneCutoffs": &h.cutoffs, "zoneSeconds": &h.zoneSeconds,
		"recoveryBPM": &h.recovery, "recoverySeconds": &h.recoverySeconds,
		"recentAverageBPM": &h.recentAverage, "recentPeakBPM": &h.recentPeak, "recentCount": &h.recentCount,
	}) {
		return false
	}
	if h.sampleCount < 1 || h.sampleCount > 100000 ||
		h.low < 20 || h.peak > 250 || h.low > h.average || h.average > h.peak ||
		(h.sampleCount == 1 && h.low != h.peak) ||
		len(h.series) < min(2, h.sampleCount) || len(h.series) > min(48, h.sampleCount) {
		return false
	}
	last := 0
	for _, pair := range h.series {
		if len(pair) != 2 || pair[0] == nil || pair[1] == nil ||
			*pair[0] < last || *pair[0] > duration || *pair[1] < h.low || *pair[1] > h.peak {
			return false
		}
		last = *pair[0]
	}
	if *h.series[0][1] != h.entry || *h.series[len(h.series)-1][1] != h.end {
		return false
	}
	if h.cutoffs != nil || h.zoneSeconds != nil {
		if len(h.cutoffs) < 1 || len(h.cutoffs) > 9 || len(h.zoneSeconds) != len(h.cutoffs)+1 {
			return false
		}
		previous := 0.0
		for _, boundary := range h.cutoffs {
			if boundary <= previous || boundary > 300 {
				return false
			}
			previous = boundary
		}
		for _, seconds := range h.zoneSeconds {
			if seconds == nil || *seconds < 0 || *seconds > duration-h.covered {
				return false
			}
			h.covered += *seconds
		}
		if h.sampleCount == 1 && h.covered > 0 {
			return false
		}
	}
	if h.recovery != nil || h.recoverySeconds != nil {
		if h.recovery == nil || *h.recovery < 20 || *h.recovery > 250 ||
			h.recoverySeconds == nil || *h.recoverySeconds < 1 || *h.recoverySeconds > 180 {
			return false
		}
	}
	if h.recentCount != nil || h.recentAverage != nil || h.recentPeak != nil {
		if h.recentCount == nil || *h.recentCount < 1 || *h.recentCount > 5 ||
			h.recentAverage == nil || h.recentPeak == nil || *h.recentAverage < 20 ||
			*h.recentAverage > *h.recentPeak || *h.recentPeak > 250 {
			return false
		}
	}
	return true
}

// Supply the comparisons and coverage arithmetic directly. Unobserved time
// is not assigned to a zone, even when one zone has all the observed time.
func (h *heartRate) describe(duration int) string {
	var b strings.Builder
	fmt.Fprintf(&b, "%d readings in BPM. First %d, low %d, mean %d, peak %d, last %d. Peak minus first %+d, last minus first %+d.\n",
		h.sampleCount, h.entry, h.low, h.average, h.peak, h.end, h.peak-h.entry, h.end-h.entry)
	b.WriteString("Selected readings (elapsed mm:ss, BPM):")
	for _, pair := range h.series {
		fmt.Fprintf(&b, " (%s, %d)", clock(*pair[0]), *pair[1])
	}
	if h.cutoffs != nil {
		fmt.Fprintf(&b, "\nZone boundaries in BPM (each starts the next zone): %v. Estimated time from nearby samples only, %s covered and %s unknown.",
			h.cutoffs, clock(h.covered), clock(duration-h.covered))
		if h.covered > 0 {
			for i, seconds := range h.zoneSeconds {
				fmt.Fprintf(&b, "\nZone %d %s (%.1f%% of covered time).", i+1, clock(*seconds), 100*float64(*seconds)/float64(h.covered))
			}
		}
	}
	if h.recovery != nil {
		fmt.Fprintf(&b, "\n%d seconds after the session: %d BPM (%+d from last reading).", *h.recoverySeconds, *h.recovery, *h.recovery-h.end)
	}
	if h.recentCount != nil {
		fmt.Fprintf(&b, "\nAcross %d recent same-mode sessions, average of means %d BPM and average peak %d BPM. This session differs by %+d and %+d BPM respectively.",
			*h.recentCount, *h.recentAverage, *h.recentPeak, h.average-*h.recentAverage, h.peak-*h.recentPeak)
	}
	return b.String()
}

// The older recoveryBPM is an early reading measured from the last sample.
// The longer cooldown has its own time offsets and uses the session peak.
type heartRateRecovery struct {
	peak                                               int
	tenBPM, tenSeconds, thirtyBPM, thirtySeconds, drop *int
}

func (r *heartRateRecovery) decode(raw []byte, peak int) bool {
	if !decodeObject(bytes.NewReader(raw), map[string]any{
		"peakBPM": &r.peak, "tenMinuteBPM": &r.tenBPM, "tenMinuteSeconds": &r.tenSeconds,
		"thirtyMinuteBPM": &r.thirtyBPM, "thirtyMinuteSeconds": &r.thirtySeconds, "dropBPM": &r.drop,
	}) || r.peak != peak || r.drop == nil {
		return false
	}
	validSample := func(bpm, seconds *int, first, last int) bool {
		return (bpm == nil && seconds == nil) || (bpm != nil && *bpm >= 20 && *bpm <= 250 &&
			seconds != nil && *seconds >= first && *seconds <= last)
	}
	if !validSample(r.tenBPM, r.tenSeconds, 300, 1199) || !validSample(r.thirtyBPM, r.thirtySeconds, 1200, 1800) {
		return false
	}
	latest := r.thirtyBPM
	if latest == nil {
		latest = r.tenBPM
	}
	return latest != nil && *r.drop == peak-*latest
}

func (r *heartRateRecovery) describe(end int) string {
	var b strings.Builder
	writeSample := func(bpm, seconds *int) {
		if bpm != nil {
			fmt.Fprintf(&b, "\nCooldown at %s after exposure measured %d BPM (%+d from peak, %+d from last session reading).",
				clock(*seconds), *bpm, *bpm-r.peak, *bpm-end)
		}
	}
	writeSample(r.tenBPM, r.tenSeconds)
	writeSample(r.thirtyBPM, r.thirtySeconds)
	return b.String()
}
