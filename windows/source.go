package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"regexp"
	"strconv"
	"time"
)

type target struct {
	Port         int
	Pipe, Secret string
}

var validPipe = regexp.MustCompile(`^[a-zA-Z0-9_.-]{1,160}$`)

func (t target) name() string {
	if t.Pipe != "" {
		return "本地管道 · " + t.Pipe
	}
	return "127.0.0.1:" + strconv.Itoa(t.Port)
}

var client = &http.Client{Timeout: 2500 * time.Millisecond, Transport: &http.Transport{Proxy: nil, DisableCompression: true, MaxIdleConns: 2, IdleConnTimeout: 10 * time.Second}, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
var denied = errors.New("控制接口需要正确的 Secret")

func decode(r *http.Response) (snapshot, error) {
	defer r.Body.Close()
	if r.StatusCode == 401 || r.StatusCode == 403 {
		return snapshot{}, denied
	}
	if r.StatusCode != 200 {
		return snapshot{}, errors.New("接口未返回连接数据")
	}
	var v struct {
		UploadTotal, DownloadTotal *int64
		Connections                []connection
	}
	err := json.NewDecoder(io.LimitReader(r.Body, 32<<20)).Decode(&v)
	if err != nil || v.UploadTotal == nil || v.DownloadTotal == nil {
		return snapshot{}, errors.New("返回数据格式不符")
	}
	return snapshot{*v.UploadTotal, *v.DownloadTotal, v.Connections}, nil
}
func (t target) read() (snapshot, error) {
	if t.Pipe != "" {
		return pipeRead(t.Pipe)
	}
	if t.Port < 1 || t.Port > 65535 {
		return snapshot{}, errors.New("端口无效")
	}
	req, _ := http.NewRequest("GET", "http://"+t.name()+"/connections", nil)
	if t.Secret != "" {
		req.Header.Set("Authorization", "Bearer "+t.Secret)
	}
	r, err := client.Do(req)
	if err != nil {
		return snapshot{}, err
	}
	return decode(r)
}
func discover(t, prev target) (snapshot, target, string) {
	opts := []target{t}
	if t == (target{}) {
		opts = nil
		if prev != (target{}) {
			if x, e := prev.read(); e == nil {
				return x, prev, ""
			} else if errors.Is(e, denied) {
				return snapshot{}, target{}, fmt.Sprintf("%s 需要授权，请在设置中填写 Secret。", prev.name())
			}
		}
		for _, s := range pipes() {
			x := target{Pipe: s}
			if x != prev {
				opts = append(opts, x)
			}
		}
		for _, p := range []int{9097, 9090} {
			x := target{Port: p}
			if x != prev {
				opts = append(opts, x)
			}
		}
	}
	msg := "未连接到 Clash，请先启动客户端，或在设置中指定控制接口。"
	for _, o := range opts {
		x, e := o.read()
		if e == nil {
			return x, o, ""
		}
		if errors.Is(e, denied) {
			msg = fmt.Sprintf("%s 需要授权，请在设置中填写 Secret。", o.name())
		}
	}
	return snapshot{}, target{}, msg
}
