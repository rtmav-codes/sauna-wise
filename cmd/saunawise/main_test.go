package main

import (
	"strings"
	"testing"
)

func TestReadOnlyKey(t *testing.T) {
	for line, want := range map[string]string{
		"OTHER=unused\nexport OPENAI_API_KEY = 'fixture' # comment\n": "fixture",
		"OPENAI_API_KEY=\"fixture\"":                                  "fixture",
		"OPENAI_API_KEY=fixture # rest":                               "fixture",
		"IGNORE_OPENAI_API_KEY=other":                                 "", "OPENAI_API_KEY='unfinished": "",
	} {
		if readKey(strings.NewReader(line)) != want {
			t.Fatal("unexpected local assignment handling")
		}
	}
}
