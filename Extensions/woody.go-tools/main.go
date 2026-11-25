package main

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"strings"
	"time"
	"unicode/utf16"

	"github.com/woody-editor/plugin-sdk/woody"
)

func main() {
	err := woody.Serve(func(ctx context.Context, host *woody.Host) error {
		if _, err := host.RegisterCommand(ctx, "woody.go-tools.insertTimestamp", func(ctx context.Context, args json.RawMessage) (any, error) {
			document, err := host.ReadDocumentRange(ctx, "", 0, 0)
			if err != nil {
				return nil, err
			}
			position := 0
			if document.Selection != nil {
				position = document.Selection.From
			}
			text := time.Now().Format("2006-01-02 15:04:05")
			return host.ApplyEdits(ctx, []woody.DocumentEdit{{URI: document.URI, Version: document.Version, Changes: []woody.Change{{From: position, To: position, Insert: text}}}})
		}); err != nil {
			return err
		}
		if _, err := host.RegisterCommand(ctx, "woody.go-tools.documentStats", func(ctx context.Context, args json.RawMessage) (any, error) {
			document, err := host.ReadDocument(ctx, "")
			if err != nil {
				return nil, err
			}
			stats := woody.Object{"lines": strings.Count(document.Text, "\n") + 1, "words": len(strings.Fields(document.Text)), "utf16Units": len(utf16.Encode([]rune(document.Text))), "bytes": len(document.Text)}
			_ = host.Output(ctx, "Statistics", fmt.Sprintf("Document: %s\nLines: %v · Words: %v · UTF-16 units: %v · Bytes: %v\n", document.URI, stats["lines"], stats["words"], stats["utf16Units"], stats["bytes"]))
			return stats, nil
		}); err != nil {
			return err
		}
		return host.Output(ctx, "Go Tools", "Go extension activated without a Node runtime.\n")
	}, nil)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
