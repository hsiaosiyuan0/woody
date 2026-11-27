package main

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"strings"

	"github.com/woody-editor/plugin-sdk/woody"
)

func main() {
	if err := woody.Serve(activate, nil); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func activate(ctx context.Context, host *woody.Host) error {
	_, err := host.RegisterCommand(ctx, "example.workspace-count.refresh", func(ctx context.Context, _ json.RawMessage) (any, error) {
		root := host.Context().RootPath
		entries, err := os.ReadDir(root)
		if err != nil {
			return nil, err
		}
		count := 0
		for _, entry := range entries {
			if entry.Type().IsRegular() && !strings.HasPrefix(entry.Name(), ".") {
				count++
			}
		}
		title := fmt.Sprintf("%d files", count)
		if count == 1 {
			title = "1 file"
		}
		return nil, host.UpdateBarItem(ctx, "statusBar", "file-count", woody.Object{
			"title": title, "tooltip": "Files directly in " + root + ". Click to recount.",
		})
	})
	return err
}
