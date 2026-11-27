// Package woody implements the Woody 1.0 extension protocol. It has no external dependencies.
package woody

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"strconv"
	"strings"
	"sync"
)

type Object = map[string]any
type Handler func(context.Context, json.RawMessage) (any, error)
type InstanceContext struct {
	InstanceID  string `json:"instanceId"`
	Generation  string `json:"generation"`
	WorkspaceID string `json:"workspaceId"`
	RootPath    string `json:"rootPath"`
}
type RPCError struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
	Data    any    `json:"data,omitempty"`
}

func (e *RPCError) Error() string { return e.Message }

type message struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id,omitempty"`
	Method  string          `json:"method,omitempty"`
	Params  json.RawMessage `json:"params,omitempty"`
	Result  json.RawMessage `json:"result,omitempty"`
	Error   *RPCError       `json:"error,omitempty"`
}
type response struct {
	result json.RawMessage
	err    error
}

type Host struct {
	mu              sync.Mutex
	writeMu         sync.Mutex
	writer          io.Writer
	pending         map[string]chan response
	handlers        map[string]Handler
	registrations   map[string]string
	operations      map[string]context.CancelFunc
	context         InstanceContext
	sequence        int
	handlerSequence int
	activate        func(context.Context, *Host) error
	deactivate      func(context.Context, *Host) error
	closed          chan struct{}
}

// Serve runs a Go extension until the host closes stdin. All logging must use stderr or Output.
func Serve(activate func(context.Context, *Host) error, deactivate func(context.Context, *Host) error) error {
	return ServeIO(os.Stdin, os.Stdout, activate, deactivate)
}

func ServeIO(reader io.Reader, writer io.Writer, activate func(context.Context, *Host) error, deactivate func(context.Context, *Host) error) error {
	h := &Host{writer: writer, pending: map[string]chan response{}, handlers: map[string]Handler{}, registrations: map[string]string{}, operations: map[string]context.CancelFunc{}, activate: activate, deactivate: deactivate, closed: make(chan struct{})}
	defer close(h.closed)
	input := bufio.NewReader(reader)
	for {
		body, err := readFrame(input)
		if errors.Is(err, io.EOF) {
			return nil
		}
		if err != nil {
			return err
		}
		var m message
		if err := json.Unmarshal(body, &m); err != nil {
			return fmt.Errorf("decode host message: %w", err)
		}
		if m.Method == "" {
			key := string(m.ID)
			h.mu.Lock()
			target := h.pending[key]
			delete(h.pending, key)
			h.mu.Unlock()
			if target != nil {
				if m.Error != nil {
					target <- response{err: m.Error}
				} else {
					target <- response{result: m.Result}
				}
			}
			continue
		}
		if m.Method == "$/cancelRequest" {
			var request struct {
				ID json.RawMessage `json:"id"`
			}
			_ = json.Unmarshal(m.Params, &request)
			h.mu.Lock()
			cancel := h.operations[string(request.ID)]
			h.mu.Unlock()
			if cancel != nil {
				cancel()
			}
			continue
		}
		if len(m.ID) == 0 {
			continue
		}
		ctx, cancel := context.WithCancel(context.Background())
		h.mu.Lock()
		h.operations[string(m.ID)] = cancel
		h.mu.Unlock()
		go func(m message) {
			defer func() { cancel(); h.mu.Lock(); delete(h.operations, string(m.ID)); h.mu.Unlock() }()
			result, err := h.handle(ctx, m)
			if err != nil {
				code := -32603
				if errors.Is(err, context.Canceled) {
					code = -32800
				}
				_ = h.send(Object{"jsonrpc": "2.0", "id": m.ID, "error": &RPCError{Code: code, Message: err.Error()}})
			} else {
				_ = h.send(Object{"jsonrpc": "2.0", "id": m.ID, "result": result})
			}
		}(m)
	}
}

func readFrame(reader *bufio.Reader) ([]byte, error) {
	length := -1
	for {
		line, err := reader.ReadString('\n')
		if err != nil {
			return nil, err
		}
		if line == "\r\n" || line == "\n" {
			break
		}
		parts := strings.SplitN(strings.TrimSpace(line), ":", 2)
		if len(parts) == 2 && strings.EqualFold(parts[0], "Content-Length") {
			length, err = strconv.Atoi(strings.TrimSpace(parts[1]))
			if err != nil {
				return nil, err
			}
		}
	}
	if length < 0 || length > 16*1024*1024 {
		return nil, fmt.Errorf("invalid Content-Length %d", length)
	}
	body := make([]byte, length)
	_, err := io.ReadFull(reader, body)
	return body, err
}

func (h *Host) send(value any) error {
	body, err := json.Marshal(value)
	if err != nil {
		return err
	}
	h.writeMu.Lock()
	defer h.writeMu.Unlock()
	_, err = fmt.Fprintf(h.writer, "Content-Length: %d\r\n\r\n", len(body))
	if err != nil {
		return err
	}
	_, err = h.writer.Write(body)
	return err
}

func (h *Host) handle(ctx context.Context, m message) (any, error) {
	switch m.Method {
	case "host/initialize":
		return Object{"protocolVersion": "1.0", "runtimeKind": "go", "capabilities": []string{"commands", "documents", "tasks", "buildProviders", "debugAdapters", "views", "workbench"}}, nil
	case "plugin/activate":
		var instance InstanceContext
		if err := json.Unmarshal(m.Params, &instance); err != nil {
			return nil, err
		}
		h.mu.Lock()
		h.context = instance
		h.mu.Unlock()
		if h.activate != nil {
			if err := h.activate(ctx, h); err != nil {
				return nil, err
			}
		}
		return Object{"activated": true, "runtime": "go"}, nil
	case "plugin/invoke":
		var invocation struct {
			HandlerID string          `json:"handlerId"`
			Arguments json.RawMessage `json:"arguments"`
			Context   InstanceContext `json:"context"`
		}
		if err := json.Unmarshal(m.Params, &invocation); err != nil {
			return nil, err
		}
		h.mu.Lock()
		handler := h.handlers[invocation.HandlerID]
		generation := h.context.Generation
		h.mu.Unlock()
		if invocation.Context.Generation != generation {
			return nil, errors.New("stale plugin generation")
		}
		if handler == nil {
			return nil, errors.New("handler is missing or disposed")
		}
		return handler(ctx, invocation.Arguments)
	case "plugin/deactivate":
		if h.deactivate != nil {
			if err := h.deactivate(ctx, h); err != nil {
				return nil, err
			}
		}
		h.mu.Lock()
		ids := make([]string, 0, len(h.registrations))
		for id := range h.registrations {
			ids = append(ids, id)
		}
		h.mu.Unlock()
		for _, id := range ids {
			_ = h.Unregister(ctx, id)
		}
		return nil, nil
	default:
		return nil, fmt.Errorf("unknown host method %s", m.Method)
	}
}

func (h *Host) Context() InstanceContext { h.mu.Lock(); defer h.mu.Unlock(); return h.context }

func (h *Host) Call(ctx context.Context, method string, parameters Object, result any) error {
	if parameters == nil {
		parameters = Object{}
	}
	h.mu.Lock()
	h.sequence++
	id := fmt.Sprintf("p:%s:%d", h.context.InstanceID, h.sequence)
	instance := h.context
	h.mu.Unlock()
	parameters["context"] = instance
	rawID, _ := json.Marshal(id)
	channel := make(chan response, 1)
	h.mu.Lock()
	h.pending[string(rawID)] = channel
	h.mu.Unlock()
	defer func() { h.mu.Lock(); delete(h.pending, string(rawID)); h.mu.Unlock() }()
	if err := h.send(Object{"jsonrpc": "2.0", "id": id, "method": method, "params": parameters}); err != nil {
		return err
	}
	select {
	case reply := <-channel:
		if reply.err != nil {
			return reply.err
		}
		if result != nil {
			return json.Unmarshal(reply.result, result)
		}
		return nil
	case <-ctx.Done():
		return ctx.Err()
	case <-h.closed:
		return io.EOF
	}
}

func (h *Host) Register(ctx context.Context, kind, id string, handler Handler, metadata Object) (string, error) {
	h.mu.Lock()
	h.handlerSequence++
	handlerID := fmt.Sprintf("handler-%d", h.handlerSequence)
	h.handlers[handlerID] = handler
	h.mu.Unlock()
	var result struct {
		ID string `json:"registrationId"`
	}
	err := h.Call(ctx, "host/register", Object{"kind": kind, "id": id, "handlerId": handlerID, "metadata": metadata}, &result)
	if err != nil {
		h.mu.Lock()
		delete(h.handlers, handlerID)
		h.mu.Unlock()
		return "", err
	}
	h.mu.Lock()
	h.registrations[result.ID] = handlerID
	h.mu.Unlock()
	return result.ID, nil
}

func (h *Host) RegisterCommand(ctx context.Context, id string, handler Handler) (string, error) {
	return h.Register(ctx, "command", id, handler, nil)
}

func (h *Host) Unregister(ctx context.Context, id string) error {
	err := h.Call(ctx, "host/unregister", Object{"registrationId": id}, nil)
	h.mu.Lock()
	delete(h.handlers, h.registrations[id])
	delete(h.registrations, id)
	h.mu.Unlock()
	return err
}

type Selection struct {
	From int `json:"from"`
	To   int `json:"to"`
}
type Document struct {
	URI       string     `json:"uri"`
	Version   int        `json:"version"`
	Text      string     `json:"text"`
	Selection *Selection `json:"selection,omitempty"`
}
type Change struct {
	From   int    `json:"from"`
	To     int    `json:"to"`
	Insert string `json:"insert"`
}
type DocumentEdit struct {
	URI     string   `json:"uri"`
	Version int      `json:"version"`
	Changes []Change `json:"changes"`
}
type EditResult struct {
	Applied    bool  `json:"applied"`
	Rejections []any `json:"rejections,omitempty"`
}

func (h *Host) ReadDocument(ctx context.Context, uri string) (Document, error) {
	var document Document
	err := h.Call(ctx, "host/documents/read", Object{"uri": uri}, &document)
	return document, err
}
func (h *Host) ReadDocumentRange(ctx context.Context, uri string, from, to int) (Document, error) {
	var document Document
	err := h.Call(ctx, "host/documents/read", Object{"uri": uri, "range": Object{"from": from, "to": to}}, &document)
	return document, err
}
func (h *Host) ApplyEdits(ctx context.Context, edits []DocumentEdit) (EditResult, error) {
	var result EditResult
	err := h.Call(ctx, "host/documents/applyEdit", Object{"edits": edits}, &result)
	return result, err
}
func (h *Host) Output(ctx context.Context, channel, text string) error {
	return h.Call(ctx, "host/output/append", Object{"channel": channel, "text": text}, nil)
}
func (h *Host) RunTask(ctx context.Context, spec Object) (Object, error) {
	var result Object
	err := h.Call(ctx, "host/tasks/run", spec, &result)
	return result, err
}

// UpdateBarItem changes the presentation of an item declared in contributes.menus.
func (h *Host) UpdateBarItem(ctx context.Context, location, id string, changes Object) error {
	return h.Call(ctx, "host/workbench/updateItem", Object{"location": location, "id": id, "changes": changes}, nil)
}

func (h *Host) ReadSetting(ctx context.Context, key string, defaultValue any) (any, error) {
	var result any
	err := h.Call(ctx, "host/settings/read", Object{"key": key, "defaultValue": defaultValue}, &result)
	return result, err
}
