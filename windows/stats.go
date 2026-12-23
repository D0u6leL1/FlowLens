package main

import (
	"bufio"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"sort"
	"strconv"
	"strings"
	"time"
)

type Bytes struct{ Up, Down int64 }

func (b Bytes) sum() int64         { return b.Up + b.Down }
func (b *Bytes) add(d Bytes)       { b.Up += d.Up; b.Down += d.Down }
func (b Bytes) diff(p Bytes) Bytes { return Bytes{max(0, b.Up-p.Up), max(0, b.Down-p.Down)} }

type connection struct {
	ID               string
	Metadata         struct{ Host, SniffHost, Process, ProcessPath string }
	Upload, Download int64
	Chains           []string
	Rule             string
}
type snapshot struct {
	UploadTotal, DownloadTotal int64
	Connections                []connection
}
type key struct{ Path, Host, Process, Rule string }
type item struct {
	key
	Bytes
}
type point struct {
	Time          int64
	Proxy, Direct float64
}
type quota struct {
	Updated, Used, Total int64
	id                   string
}
type view struct {
	Connected, Paused, Save             bool
	Source, Problem, File, FileError    string
	Start, Seconds, Gaps                int64
	Kernel, Proxy, Direct, Other, Match Bytes
	Chart                               []point
	Rows                                []item
	Quota, Initial                      *quota
}
type stats struct {
	view
	prev    map[string]Bytes
	total   Bytes
	at      time.Time
	samples map[key]Bytes
	elapsed time.Duration
}

func clean(s string) string {
	s = strings.Map(func(r rune) rune {
		if r < 32 || r == 127 || r >= 0x202a && r <= 0x202e || r >= 0x2066 && r <= 0x2069 {
			return -1
		}
		return r
	}, s)
	return string([]rune(s)[:min(128, len([]rune(s)))])
}
func classify(c *connection) key {
	m := c.Metadata
	h := strings.ToLower(strings.TrimSuffix(m.Host, "."))
	if h == "" {
		h = strings.ToLower(m.SniffHost)
	}
	if net.ParseIP(strings.Trim(h, "[]")) != nil || h == "" || strings.ContainsAny(h, "/:@?# \\") {
		h = "未知域名"
	}
	p := m.Process
	if p == "" {
		p = m.ProcessPath
	}
	if i := strings.LastIndexAny(p, "/\\"); i >= 0 {
		p = p[i+1:]
	}
	if p == "" {
		p = "未知进程"
	}
	k := key{"other", clean(h), clean(p), clean(c.Rule)}
	if len(c.Chains) > 0 {
		switch strings.ToUpper(c.Chains[0]) {
		case "DIRECT":
			k.Path = "direct"
		case "REJECT", "REJECT-DROP", "COMPATIBLE", "PASS", "":
		default:
			k.Path = "proxy"
		}
	}
	return k
}
func (s *stats) sample(x snapshot, t time.Time) {
	if s.samples == nil {
		s.samples = map[key]Bytes{}
	}
	if s.Start == 0 {
		s.Start = t.UnixMilli()
	}
	total := Bytes{x.UploadTotal, x.DownloadTotal}
	dt := t.Sub(s.at)
	valid := s.prev != nil
	if valid && (dt <= 0 || dt > 10*time.Second || total.Up < s.total.Up || total.Down < s.total.Down) {
		valid = false
		s.Gaps++
	}
	if valid {
		s.elapsed += dt
		s.Seconds = int64(s.elapsed.Seconds())
		s.Kernel.add(total.diff(s.total))
	}
	now := make(map[string]Bytes, len(x.Connections))
	var proxy, direct int64
	for i := range x.Connections {
		c := &x.Connections[i]
		if c.ID == "" {
			continue
		}
		v := Bytes{c.Upload, c.Download}
		now[c.ID] = v
		if !valid {
			continue
		}
		d := v.diff(s.prev[c.ID])
		if d.sum() == 0 {
			continue
		}
		k := classify(c)
		switch k.Path {
		case "proxy":
			s.Proxy.add(d)
			proxy += d.sum()
			if strings.EqualFold(k.Rule, "match") {
				s.Match.add(d)
			}
		case "direct":
			s.Direct.add(d)
			direct += d.sum()
		default:
			s.Other.add(d)
		}
		if len(s.samples) >= 30000 {
			if _, ok := s.samples[k]; !ok {
				k = key{k.Path, "其余域名（已达上限）", "—", k.Rule}
			}
		}
		b := s.samples[k]
		b.add(d)
		s.samples[k] = b
	}
	if valid {
		s.Chart = append(s.Chart, point{t.UnixMilli(), float64(proxy) / dt.Seconds(), float64(direct) / dt.Seconds()})
		if len(s.Chart) > 1801 {
			s.Chart = s.Chart[len(s.Chart)-1801:]
		}
	}
	s.total = total
	s.prev = now
	s.at = t
}
func (s *stats) result() view {
	v := s.view
	v.Chart = slices.Clone(s.Chart)
	v.Rows = make([]item, 0, len(s.samples))
	for k, b := range s.samples {
		v.Rows = append(v.Rows, item{k, b})
	}
	sort.Slice(v.Rows, func(i, j int) bool { return v.Rows[i].sum() > v.Rows[j].sum() })
	return v
}

var one = regexp.MustCompile(`(?m)^current:[ \t]*['"]?([\w-]+)`)
var block = regexp.MustCompile(`(?m)^[ \t]*- uid:[ \t]*['"]?([\w-]+)['"]?[ \t]*\r?$`)
var numbers = regexp.MustCompile(`(?m)^[ \t]+(updated|upload|download|total):[ \t]*(\d+)`)

func parseQuota(data []byte) *quota {
	a := one.FindSubmatch(data)
	if len(a) < 2 {
		return nil
	}
	parts := block.FindAllSubmatchIndex(data, -1)
	for i, p := range parts {
		if string(data[p[2]:p[3]]) != string(a[1]) {
			continue
		}
		end := len(data)
		if i+1 < len(parts) {
			end = parts[i+1][0]
		}
		ns := map[string]int64{}
		for _, f := range numbers.FindAllSubmatch(data[p[1]:end], -1) {
			ns[string(f[1])], _ = strconv.ParseInt(string(f[2]), 10, 64)
		}
		if len(ns) == 4 && ns["total"] > 0 && ns["updated"] > 0 {
			return &quota{ns["updated"], ns["upload"] + ns["download"], ns["total"], string(a[1])}
		}
	}
	return nil
}
func localQuota() *quota {
	root, err := os.UserConfigDir()
	if err != nil {
		return nil
	}
	d, err := os.ReadFile(filepath.Join(root, "io.github.clash-verge-rev.clash-verge-rev", "profiles.yaml"))
	if err != nil {
		return nil
	}
	return parseQuota(d)
}
func report(v view) error {
	if !v.Save || v.Start == 0 || v.File == "" {
		return nil
	}
	if err := os.MkdirAll(filepath.Dir(v.File), 0700); err != nil {
		return err
	}
	f, err := os.CreateTemp(filepath.Dir(v.File), "session-*.tmp")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	w := bufio.NewWriter(f)
	fmt.Fprintf(w, "\ufeffFlowLens · Clash 本机流量报告\r\n开始 %s   有效采样 %d 秒   中断 %d 次\r\n", time.UnixMilli(v.Start).Format("2006-01-02 15:04:05"), v.Seconds, v.Gaps)
	for i, b := range []Bytes{v.Proxy, v.Direct, v.Match, v.Other, v.Kernel} {
		fmt.Fprintf(w, "%s   %.3f MB   ↑ %.3f MB   ↓ %.3f MB\r\n", []string{"代理", "直连", "其中代理兜底", "其他", "内核合计"}[i], float64(b.sum())/1e6, float64(b.Up)/1e6, float64(b.Down)/1e6)
	}
	if v.Quota != nil {
		fmt.Fprintf(w, "订阅快照 %s   已用 %.3f / %.3f GiB（含其他设备）\r\n", time.Unix(v.Quota.Updated, 0).Format("01-02 15:04"), float64(v.Quota.Used)/(1<<30), float64(v.Quota.Total)/(1<<30))
	}
	fmt.Fprint(w, "\r\n短连接可能漏计。以下单位为字节。\r\n出口\t域名\t进程\t规则\t上传\t下载\r\n")
	for _, r := range v.Rows {
		fmt.Fprintf(w, "%s\t%s\t%s\t%s\t%d\t%d\r\n", map[string]string{"direct": "直连", "proxy": "代理", "other": "其他"}[r.Path], r.Host, r.Process, r.Rule, r.Up, r.Down)
	}
	err = w.Flush()
	ce := f.Close()
	if err != nil {
		return err
	}
	if ce != nil {
		return ce
	}
	return os.Rename(f.Name(), v.File)
}
