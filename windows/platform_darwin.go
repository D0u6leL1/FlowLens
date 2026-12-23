package main

import (
	"bufio"
	"fmt"
	"net"
	"net/http"
	"os"
	"time"
)

func pipes() []string { return []string{"verge-mihomo"} }
func pipeRead(name string) (snapshot, error) {
	c, e := net.DialTimeout("unix", fmt.Sprintf("/var/run/clash-verge-service/users/%d/verge-mihomo.sock", os.Getuid()), time.Second)
	if e != nil {
		return snapshot{}, e
	}
	defer c.Close()
	c.SetDeadline(time.Now().Add(2 * time.Second))
	req, _ := http.NewRequest("GET", "http://localhost/connections", nil)
	req.Close = true
	if e = req.Write(c); e != nil {
		return snapshot{}, e
	}
	r, e := http.ReadResponse(bufio.NewReader(c), req)
	if e != nil {
		return snapshot{}, e
	}
	return decode(r)
}
func launch(url string) { fmt.Println(url) }
func alert(msg string)  { fmt.Println(msg) }
