// Vercel function. The development listener is a separate executable.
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
