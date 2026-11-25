package main

import (
	"bufio"
	"context"
	"fmt"
	"io"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

type miRecord struct {
	token  int
	kind   byte
	class  string
	fields map[string]any
	stream string
}

// MI is a recursive tuple/list grammar. A regexp cannot parse nested variable values.
type miParser struct {
	data   string
	offset int
}

func (p *miParser) peek() byte {
	if p.offset >= len(p.data) {
		return 0
	}
	return p.data[p.offset]
}
func (p *miParser) atom() string {
	start := p.offset
	for p.peek() != 0 && p.peek() != '=' && p.peek() != ',' && p.peek() != '}' && p.peek() != ']' {
		p.offset++
	}
	return p.data[start:p.offset]
}
func (p *miParser) quoted() (string, error) {
	start := p.offset
	p.offset++
	for p.peek() != 0 {
		b := p.peek()
		p.offset++
		if b == '\\' {
			if p.peek() != 0 {
				p.offset++
			}
			continue
		}
		if b == '"' {
			raw := p.data[start:p.offset]
			// GDB's C strings permit \e, while Go's strconv does not.
			raw = strings.ReplaceAll(raw, `\e`, `\x1b`)
			value, err := strconv.Unquote(raw)
			if err != nil {
				return "", fmt.Errorf("MI string: %w", err)
			}
			return value, nil
		}
	}
	return "", fmt.Errorf("unterminated MI string")
}
func (p *miParser) value() (any, error) {
	switch p.peek() {
	case '"':
		return p.quoted()
	case '{':
		p.offset++
		value, err := p.fields('}')
		return value, err
	case '[':
		p.offset++
		result := []any{}
		for p.peek() != 0 && p.peek() != ']' {
			start := p.offset
			var item any
			var err error
			if p.peek() != '"' && p.peek() != '{' && p.peek() != '[' {
				key := p.atom()
				if p.peek() == '=' {
					p.offset++
					var value any
					value, err = p.value()
					item = map[string]any{key: value}
				} else {
					p.offset = start
					item, err = p.value()
				}
			} else {
				item, err = p.value()
			}
			if err != nil {
				return nil, err
			}
			result = append(result, item)
			if p.peek() == ',' {
				p.offset++
			} else if p.peek() != ']' {
				return nil, fmt.Errorf("invalid MI list at %d", p.offset)
			}
		}
		if p.peek() != ']' {
			return nil, fmt.Errorf("unterminated MI list")
		}
		p.offset++
		return result, nil
	default:
		value := p.atom()
		if value == "" {
			return nil, fmt.Errorf("missing MI value at %d", p.offset)
		}
		return value, nil
	}
}
func (p *miParser) fields(end byte) (map[string]any, error) {
	result := map[string]any{}
	for p.peek() != 0 && (end == 0 || p.peek() != end) {
		key := p.atom()
		if key == "" || p.peek() != '=' {
			return nil, fmt.Errorf("invalid MI field at %d", p.offset)
		}
		p.offset++
		value, err := p.value()
		if err != nil {
			return nil, err
		}
		result[key] = value
		if p.peek() == ',' {
			p.offset++
		} else {
			break
		}
	}
	if end != 0 {
		if p.peek() != end {
			return nil, fmt.Errorf("unterminated MI tuple")
		}
		p.offset++
	}
	return result, nil
}
func parseMI(line string) (miRecord, error) {
	p := miParser{data: strings.TrimSpace(line)}
	r := miRecord{}
	for p.peek() >= '0' && p.peek() <= '9' {
		r.token = r.token*10 + int(p.peek()-'0')
		p.offset++
	}
	r.kind = p.peek()
	if r.kind == 0 {
		return r, io.EOF
	}
	p.offset++
	if strings.ContainsRune("~@&", rune(r.kind)) {
		value, err := p.quoted()
		r.stream = value
		return r, err
	}
	if !strings.ContainsRune("^*+=", rune(r.kind)) {
		return r, fmt.Errorf("not an MI record")
	}
	r.class = p.atom()
	if p.peek() == ',' {
		p.offset++
		var err error
		r.fields, err = p.fields(0)
		return r, err
	}
	r.fields = map[string]any{}
	return r, nil
}

type miClient struct {
	cmd      *exec.Cmd
	input    io.WriteCloser
	writeMu  sync.Mutex
	mu       sync.Mutex
	pending  map[int]chan miRecord
	next     atomic.Int64
	done     chan struct{}
	onRecord func(miRecord)
	onExit   func(error)
}

func startMI(executable, directory string, onRecord func(miRecord), onExit func(error)) (*miClient, error) {
	cmd := exec.Command(executable, "--interpreter=mi2", "--quiet", "--nx")
	cmd.Dir = directory
	cmd.Env = os.Environ()
	input, err := cmd.StdinPipe()
	if err != nil {
		return nil, err
	}
	output, err := cmd.StdoutPipe()
	if err != nil {
		return nil, err
	}
	errors, err := cmd.StderrPipe()
	if err != nil {
		return nil, err
	}
	client := &miClient{cmd: cmd, input: input, pending: map[int]chan miRecord{}, done: make(chan struct{}), onRecord: onRecord, onExit: onExit}
	if err := cmd.Start(); err != nil {
		return nil, err
	}
	readerDone := make(chan struct{})
	go func() {
		defer close(readerDone)
		scanner := bufio.NewScanner(output)
		scanner.Buffer(make([]byte, 65536), 16*1024*1024)
		for scanner.Scan() {
			record, err := parseMI(scanner.Text())
			if err != nil {
				continue
			}
			if record.kind == '^' && record.token != 0 {
				client.mu.Lock()
				channel := client.pending[record.token]
				delete(client.pending, record.token)
				client.mu.Unlock()
				if channel != nil {
					channel <- record
				}
			} else if client.onRecord != nil {
				client.onRecord(record)
			}
		}
	}()
	go func() {
		scanner := bufio.NewScanner(errors)
		scanner.Buffer(make([]byte, 4096), 1024*1024)
		for scanner.Scan() {
			if client.onRecord != nil {
				client.onRecord(miRecord{kind: '&', stream: scanner.Text() + "\n"})
			}
		}
	}()
	go func() {
		<-readerDone
		err := cmd.Wait()
		close(client.done)
		if client.onExit != nil {
			client.onExit(err)
		}
	}()
	return client, nil
}
func (c *miClient) request(command string) (map[string]any, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()
	token := int(c.next.Add(1))
	channel := make(chan miRecord, 1)
	c.mu.Lock()
	c.pending[token] = channel
	c.mu.Unlock()
	defer func() { c.mu.Lock(); delete(c.pending, token); c.mu.Unlock() }()
	c.writeMu.Lock()
	_, err := fmt.Fprintf(c.input, "%d%s\n", token, command)
	c.writeMu.Unlock()
	if err != nil {
		return nil, err
	}
	select {
	case record := <-channel:
		if record.class == "error" {
			return nil, fmt.Errorf("%s", text(record.fields["msg"]))
		}
		return record.fields, nil
	case <-ctx.Done():
		return nil, fmt.Errorf("GDB timed out: %s", command)
	case <-c.done:
		return nil, fmt.Errorf("GDB exited")
	}
}
func (c *miClient) close() {
	if c == nil {
		return
	}
	c.writeMu.Lock()
	_, _ = fmt.Fprint(c.input, "-gdb-exit\n")
	c.writeMu.Unlock()
	select {
	case <-c.done:
	case <-time.After(time.Second):
		if c.cmd.Process != nil {
			_ = c.cmd.Process.Kill()
		}
	}
}
func miQuote(value string) string { return strconv.Quote(value) }
func text(value any) string {
	switch v := value.(type) {
	case string:
		return v
	case nil:
		return ""
	default:
		return fmt.Sprint(v)
	}
}
func number(value any) int { result, _ := strconv.Atoi(text(value)); return result }
func object(value any) map[string]any {
	if value, ok := value.(map[string]any); ok {
		return value
	}
	return map[string]any{}
}
func list(value any) []any {
	if value, ok := value.([]any); ok {
		return value
	}
	return nil
}
func unwrap(value any, key string) map[string]any {
	item := object(value)
	if value, ok := item[key]; ok {
		return object(value)
	}
	return item
}
