// Local development only. The OpenAI key never goes into a build flag or argv.
package main

import (
	"bufio"
	"flag"
	"fmt"
	"io"
	"net/http"
	"os"
	"strings"
	"time"

	"saunawise/summary"
)

// Read only the named assignment. Never source the file, expand variables,
// forward other values, or report its contents in an error.
func readKey(r io.Reader) string {
	scanner := bufio.NewScanner(r)
	for scanner.Scan() {
		name, value, found := strings.Cut(strings.TrimSpace(strings.TrimPrefix(strings.TrimSpace(scanner.Text()), "export ")), "=")
		if !found || strings.TrimSpace(name) != "OPENAI_API_KEY" {
			continue
		}
		value = strings.TrimSpace(value)
		if len(value) > 0 && (value[0] == '"' || value[0] == '\'') {
			end := strings.IndexByte(value[1:], value[0])
			if end < 0 {
				return ""
			}
			value = value[1 : 1+end]
		} else {
			value, _, _ = strings.Cut(value, "#")
		}
		return strings.TrimSpace(value)
	}
	return ""
}

func main() {
	file := flag.String("env-file", "", "read OPENAI_API_KEY from this local file instead of the process environment")
	flag.Parse()
	key := os.Getenv("OPENAI_API_KEY")
	if *file != "" {
		f, err := os.Open(*file)
		if err != nil {
			fmt.Fprintln(os.Stderr, "Cannot open the local environment file.")
			os.Exit(1)
		}
		key = readKey(f)
		f.Close()
	}
	if strings.TrimSpace(key) == "" {
		fmt.Fprintln(os.Stderr, "Set OPENAI_API_KEY on the server or specify -env-file.")
		os.Exit(1)
	}
	server := &http.Server{
		Addr: summary.LocalAddr, Handler: summary.Local(key),
		ReadHeaderTimeout: 3 * time.Second, ReadTimeout: 5 * time.Second,
		WriteTimeout: summary.HandlerTimeout + 10*time.Second, IdleTimeout: 30 * time.Second, MaxHeaderBytes: 16 << 10,
	}
	fmt.Println("SaunaWise local summaries on http://" + server.Addr + summary.Path)
	if err := server.ListenAndServe(); err != nil {
		fmt.Fprintln(os.Stderr, "Cannot serve on the local address.")
		os.Exit(1)
	}
}
