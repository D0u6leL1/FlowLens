package main

import (
	"encoding/json"
	"fmt"
	"math"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestCount(t *testing.T) {
	var s stats
	now := time.Now()
	c := connection{ID: "a", Chains: []string{"DIRECT", "group"}, Download: 100}
	c.Metadata.Host = "a.com"
	p := connection{ID: "b", Chains: []string{"node", "fallback"}, Rule: "Match", Upload: 50}
	p.Metadata.ProcessPath = `C:\program\browser.exe`
	p.Metadata.Host = "10.0.0.1"
	next := func(up, down int64, cs ...connection) {
		s.sample(snapshot{up, down, cs}, now)
		now = now.Add(time.Second)
	}
	next(800, 1200, c)
	c.Download += 25
	next(850, 1225, c, p)
	if s.Direct.Down != 25 || s.Proxy.Up != 50 || s.Match.Up != 50 || s.Kernel.sum() != 75 || s.Seconds != 1 || classify(&p).Process != "browser.exe" || classify(&p).Host != "未知域名" {
		t.Fatal(s)
	}
	next(4, 9, p)
	p.Upload += 3
	next(7, 9, p)
	if s.Gaps != 1 || s.Proxy.Up != 53 {
		t.Fatal(s)
	}
	s.prev = nil
	p.Upload += 600
	next(607, 9, p)
	if s.Proxy.Up != 53 {
		t.Fatal(s)
	}
	s.File = filepath.Join(t.TempDir(), "a.txt")
	s.Save = true
	for i := 0; i < 2; i++ {
		if err := report(s.result()); err != nil {
			t.Fatal(err)
		}
	}
	z, err := os.ReadFile(s.File)
	if err != nil || !strings.Contains(string(z), "browser.exe") || strings.Contains(string(z), "10.0.0.1") {
		t.Fatal(string(z))
	}
}
func TestQuota(t *testing.T) {
	q := parseQuota([]byte("current: ab1\r\nitems:\r\n- uid: ab1\r\n  extra:\r\n    upload: 15\r\n    download: 8\r\n    total: 50\r\n  updated: 1634\r\n- uid: ab2\r\n  updated: 9090\r\n"))
	if q == nil || q.Updated != 1634 || q.Used != 23 {
		t.Fatal(q)
	}
}
func TestHTTP(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "GET" || r.URL.Path != "/connections" {
			t.Error("bad path")
		}
		if r.Header.Get("Authorization") != "Bearer test" {
			w.WriteHeader(401)
			return
		}
		fmt.Fprint(w, `{"uploadTotal":2345,"downloadTotal":123,"connections":[{"id":"abc","upload":45,"metadata":{"host":"example.test"},"chains":["DIRECT"]}]}`)
	}))
	defer srv.Close()
	x := target{Port: srv.Listener.Addr().(*net.TCPAddr).Port}
	if _, e := x.read(); e != denied {
		t.Fatal(e)
	}
	x.Secret = "test"
	v, e := x.read()
	if e != nil || v.UploadTotal != 2345 || v.Connections[0].Metadata.Host != "example.test" {
		t.Fatal(e, v)
	}
	a := &app{}
	a.reset()
	h := a.handler("localhost", "pass")
	for _, pass := range []bool{false, true} {
		r := httptest.NewRequest("POST", "http://localhost/state", nil)
		if pass {
			r.Header.Set("X-FlowLens", "pass")
		}
		w := httptest.NewRecorder()
		h(w, r)
		if (w.Code == 200) != pass {
			t.Fatalf("%v", w.Code)
		}
	}
}
func TestLive(t *testing.T) {
	if os.Getenv("LIVE") == "" {
		t.Skip()
	}
	var s stats
	for i := 0; i < 7; i++ {
		x, e := pipeRead("verge-mihomo")
		if e != nil {
			t.Fatal(e)
		}
		s.sample(x, time.Now())
		if i < 6 {
			time.Sleep(time.Second)
		}
	}
	q := localQuota()
	fmt.Println("kernel / direct / proxy / rows / quota available", s.Kernel.sum(), s.Direct.sum(), s.Proxy.sum(), len(s.samples), q != nil)
}
func TestPreview(t *testing.T) {
	if os.Getenv("PREVIEW") == "" {
		t.Skip()
	}
	ln, e := net.Listen("tcp4", "127.0.0.1:0")
	if e != nil {
		t.Fatal(e)
	}
	a := &app{folder: t.TempDir()}
	a.reset()
	s := &a.s
	s.Connected = true
	s.Source = "本地管道 · verge-mihomo"
	s.Seconds = 4397
	s.Start = time.Now().UnixMilli() - 4397000
	s.Quota = &quota{time.Now().Unix(), 73 << 30, 188 << 30, "test"}
	s.Save = true
	s.samples = map[key]Bytes{}
	for i, name := range []string{"github.com", "chatgpt.com", "cdn.example.net", "api.openai.com", "youtube.com", "raw.githubusercontent.com", "google.com", "dl.example.com", "developer.apple.com", "cdn.example.org", "a.example.com", "office.com", "img.example.net", "www.bilibili.com", "pan.baidu.com", "music.163.com", "ftn.qq.com"} {
		k := key{"proxy", name, []string{"msedge.exe", "Codex.exe", "chrome.exe", "Code.exe"}[i%4], "DomainSuffix"}
		v := Bytes{int64(83723001 * math.Pow(.75, float64(i))), int64(551532400 * math.Pow(.65, float64(i)))}
		if i >= 13 {
			k.Path = "direct"
			v.Down *= 400
			s.Direct.add(v)
		} else {
			s.Proxy.add(v)
		}
		if i == 2 || i == 7 {
			k.Rule = "Match"
			s.Match.add(v)
		}
		s.Kernel.add(v)
		s.samples[k] = v
	}
	s.Kernel.Down += 3850000
	for i := 0; i <= 1800; i++ {
		x := float64(i)
		p := 1e6 * (.34 + math.Pow(math.Sin(x*.18), 6)*(1.8+.9*math.Sin(x*.87)) + .24*math.Sin(x*1.8))
		d := 1e6 * (.89 + math.Pow(math.Cos(x*.131), 8)*(3+.64*math.Sin(x*.7)) + .47*math.Cos(x*1.2))
		s.Chart = append(s.Chart, point{time.Now().UnixMilli() - int64(1800-i)*1000, p, d})
	}
	b, _ := json.Marshal(s.result())
	os.WriteFile("../preview.json", b, 0600)
	fmt.Println("http://" + ln.Addr().String() + "/#test")
	http.Serve(ln, a.handler(ln.Addr().String(), "test"))
}
