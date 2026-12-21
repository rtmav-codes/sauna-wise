// Vercel function. The development listener is a separate executable.
package handler

import (
	"net/http"
	"os"
	"saunawise/internal/summary"
)

var summaries = summary.Hosted(os.Getenv("OPENAI_API_KEY"), os.Getenv("SUPABASE_URL"), os.Getenv("SUPABASE_PUBLISHABLE_KEY"))

func Handler(w http.ResponseWriter, r *http.Request) {
	summaries.ServeHTTP(w, r)
}
