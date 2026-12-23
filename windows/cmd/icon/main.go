// Produces a single Windows icon resource in two COFF variants, without a Windows SDK.
package main

import (
	"bytes"
	"encoding/binary"
	"image"
	"image/color"
	"image/png"
	"math"
	"os"
)

func main() {
	im := image.NewRGBA(image.Rect(0, 0, 256, 256))
	for i := 0; i < 256; i++ {
		for j := 0; j < 256; j++ {
			x, y := (float64(i)+.5)*48/256, (float64(j)+.5)*48/256
			if math.Hypot(math.Max(0, math.Abs(x-24)-11), math.Max(0, math.Abs(y-24)-11)) > 13 {
				continue
			}
			c := color.RGBA{23, 41, 72, 255}
			for idx, s := range [][4]float64{{9, 27, 16, 27}, {16, 27, 21, 14}, {21, 14, 28, 34}, {28, 34, 33, 21}, {33, 21, 39, 21}, {9, 18, 13, 18}, {35, 30, 39, 30}} {
				a, b, u, v := x-s[0], y-s[1], s[2]-s[0], s[3]-s[1]
				t := max(0, min(1, (a*u+b*v)/(u*u+v*v)))
				if math.Hypot(a-t*u, b-t*v) <= 2.15 {
					c = color.RGBA{96, 239, 209, 255}
					if idx >= 5 {
						c = color.RGBA{179, 190, 255, 255}
					}
				}
			}
			im.SetRGBA(i, j, c)
		}
	}
	var icon, resource bytes.Buffer
	png.Encode(&icon, im)
	var out *bytes.Buffer
	w := func(a ...int) {
		for _, v := range a {
			binary.Write(out, binary.LittleEndian, uint16(v))
		}
	}
	d := func(a ...int) {
		for _, v := range a {
			binary.Write(out, binary.LittleEndian, uint32(v))
		}
	}
	out = &resource
	dir := func(n int) { d(0, 0, 0); w(0, n) }
	dir(2)
	d(3, 0x80000020, 14, 0x80000038)
	dir(1)
	d(1, 0x80000050)
	dir(1)
	d(1, 0x80000068)
	dir(1)
	d(1033, 128)
	dir(1)
	d(1033, 144)
	d(184, icon.Len(), 0, 0, 160, 20, 0, 0)
	w(0, 1, 1)
	d(0)
	w(1, 32)
	d(icon.Len())
	w(1)
	d(0)
	resource.Write(icon.Bytes())
	for arch, m := range map[string][2]int{"amd64": {0x8664, 3}, "arm64": {0xaa64, 2}} {
		out = &bytes.Buffer{}
		n := resource.Len()
		w(m[0], 1)
		d(0, 60+n+20, 1)
		w(0, 0)
		out.WriteString(".rsrc\x00\x00\x00")
		d(0, 0, n, 60, 60+n, 0)
		w(2, 0)
		d(0x40300040)
		out.Write(resource.Bytes())
		for _, off := range []int{128, 144} {
			d(off, 0)
			w(m[1])
		}
		out.WriteString(".rsrc\x00\x00\x00")
		d(0)
		w(1, 0, 3)
		d(4)
		if err := os.WriteFile("icon_windows_"+arch+".syso", out.Bytes(), 0644); err != nil {
			panic(err)
		}
	}
}
