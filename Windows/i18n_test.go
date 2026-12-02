package main

import (
	"encoding/json"
	"regexp"
	"slices"
	"strings"
	"testing"
)

func TestBundledTranslationCatalogsUseTheSameMessagesAndPlaceholders(t *testing.T) {
	readCatalog := func(t *testing.T, locale string) map[string]string {
		t.Helper()
		data, err := assets.ReadFile("web/i18n-" + locale + ".json")
		if err != nil {
			t.Fatalf("embedded catalog %s: %v", locale, err)
		}
		var dictionary map[string]string
		if err := json.Unmarshal(data, &dictionary); err != nil || len(dictionary) == 0 {
			t.Fatalf("invalid catalog %s: %v", locale, err)
		}
		return dictionary
	}
	keys := readCatalog(t, "en")
	placeholder := regexp.MustCompile(`\{[a-zA-Z0-9_]+\}`)
	for _, locale := range []string{"en", "zh-Hant", "es", "fr", "de", "pt-BR", "ja", "ko", "ar", "hi", "id", "ru"} {
		t.Run(locale, func(t *testing.T) {
			catalog := readCatalog(t, locale)
			if len(catalog) != len(keys) {
				t.Errorf("expected %d keys, found %d", len(keys), len(catalog))
			}
			for key := range keys {
				translation := catalog[key]
				if strings.TrimSpace(translation) == "" {
					t.Errorf("missing translation for %q", key)
					continue
				}
				source := placeholder.FindAllString(key, -1)
				translated := placeholder.FindAllString(translation, -1)
				slices.Sort(source)
				slices.Sort(translated)
				if !slices.Equal(source, translated) {
					t.Errorf("placeholders for %q changed from %v to %v", key, source, translated)
				}
			}
		})
	}
}
