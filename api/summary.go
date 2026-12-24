// Vercel entry point for authenticated timing and heart-rate summaries.
// The function budget in vercel.json includes headroom over summary.HandlerTimeout.
package handler

import (
	"net/http"
	"os"

	"saunawise/summary"
)

var summaries = summary.HostedFromEnv(os.LookupEnv)

func Handler(w http.ResponseWriter, r *http.Request) {
	summaries.ServeHTTP(w, r)
}
