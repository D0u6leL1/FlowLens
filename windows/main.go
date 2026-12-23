package main

import (
	"crypto/rand"
	_ "embed"
	"encoding/json"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

//go:embed index.html
var page []byte

type app struct {
	sync.Mutex
	s                      stats
	cfg, chosen            target
	generation             int
	seen, closed, lastSave time.Time
	folder                 string
	started                bool
	lastQuota              time.Time
}

func (a *app) reset() {
	a.generation++
	a.s = stats{view: view{Save: a.s.Save}}
	a.s.File = filepath.Join(a.folder, "FlowLens-"+time.Now().Format("20060102-150405.000")+".txt")
	a.lastSave = time.Now()
}
func (a *app) save() {
	if a.s.Save && a.s.Start != 0 {
		if report(a.s.result()) != nil {
			a.s.FileError = "无法写入自动报告，请手动导出 CSV"
		} else {
			a.s.FileError = ""
		}
	}
	a.lastSave = time.Now()
}
func (a *app) poll() {
	a.Lock()
	if a.s.Paused {
		a.Unlock()
		return
	}
	t, old, g := a.cfg, a.chosen, a.generation
	a.Unlock()
	x, c, msg := discover(t, old)
	a.Lock()
	defer a.Unlock()
	if a.generation != g {
		return
	}
	s := &a.s
	if msg != "" || c != old {
		if s.prev != nil {
			s.Gaps++
		}
		s.prev = nil
	}
	s.Problem = msg
	s.Connected = msg == ""
	if s.Connected {
		a.chosen = c
		s.Source = c.name()
		s.sample(x, time.Now())
		if c.Port == 0 && strings.Contains(c.Pipe, "verge") && (time.Since(a.lastQuota) > 15*time.Second || s.Seconds == 0) {
			a.lastQuota = time.Now()
			q := localQuota()
			if q != nil {
				if s.Initial == nil || s.Initial.id != q.id || s.Initial.Used > q.Used {
					s.Initial = q
				}
				s.Quota = q
			}
		}
		if time.Since(a.lastSave) > 30*time.Second {
			a.save()
		}
	}
}
func (a *app) handler(host, token string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Referrer-Policy", "no-referrer")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Content-Security-Policy", "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'")
		if r.Host != host {
			http.Error(w, "invalid host", 403)
			return
		}
		if r.URL.Path == "/" && r.Method == "GET" {
			w.Header().Set("Content-Type", "text/html; charset=utf-8")
			w.Write(page)
			return
		}
		if r.Method != "POST" || r.Header.Get("X-FlowLens") != token || (r.Header.Get("Origin") != "" && r.Header.Get("Origin") != "http://"+host) {
			http.Error(w, "forbidden", 403)
			return
		}
		a.Lock()
		a.started = true
		a.seen = time.Now()
		a.closed = time.Time{}
		switch r.URL.Path {
		case "/close":
			a.closed = time.Now()
		case "/pause":
			a.generation++
			a.s.Paused = !a.s.Paused
			a.s.prev = nil
			a.save()
		case "/reset":
			a.save()
			a.reset()
		case "/settings":
			var d struct {
				Port             int
				Pipe, Secret     string
				Save, KeepSecret bool
			}
			if json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&d) != nil || d.Port < 0 || d.Port > 65535 || d.Pipe != "" && !validPipe.MatchString(d.Pipe) || d.Port != 0 && d.Pipe != "" || strings.ContainsAny(d.Secret, "\r\n") {
				a.Unlock()
				http.Error(w, "请检查端口和管道名", 400)
				return
			}
			if d.Port == 0 {
				d.Secret = ""
			}
			if d.KeepSecret && d.Port != 0 && d.Port == a.cfg.Port && d.Secret == "" {
				d.Secret = a.cfg.Secret
			}
			next := target{d.Port, d.Pipe, d.Secret}
			if next != a.cfg {
				a.save()
				a.cfg = next
				a.chosen = target{}
				a.reset()
			}
			a.s.Save = d.Save
			a.s.FileError = ""
		case "/state":
		default:
			a.Unlock()
			http.NotFound(w, r)
			return
		}
		v := struct {
			view
			Port      int
			Pipe      string
			HasSecret bool
		}{a.s.result(), a.cfg.Port, a.cfg.Pipe, a.cfg.Secret != ""}
		a.Unlock()
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(v)
	}
}
func main() {
	ln, e := net.Listen("tcp4", "127.0.0.1:0")
	if e != nil {
		alert("本机端口不可用")
		return
	}
	addr := ln.Addr().String()
	token := rand.Text()
	folder, _ := os.UserCacheDir()
	a := &app{seen: time.Now(), folder: filepath.Join(folder, "FlowLens", "Reports")}
	a.s.Save = true
	a.reset()
	server := &http.Server{Handler: a.handler(addr, token), ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 7 * time.Second, WriteTimeout: 10 * time.Second, MaxHeaderBytes: 8192}
	go server.Serve(ln)
	launch("http://" + addr + "/#" + token)
	ticker := time.NewTicker(time.Second)
	for {
		a.Lock()
		exit := !a.closed.IsZero() && time.Since(a.closed) > 4*time.Second || time.Since(a.seen) > 4*time.Minute
		if exit {
			a.save()
			a.Unlock()
			return
		}
		ready := a.started
		a.Unlock()
		if ready {
			a.poll()
		}
		<-ticker.C
	}
}
