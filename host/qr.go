package main

import (
	"errors"
	"fmt"
	"strings"
)

// 二维码：只用字节模式、纠错等级 L、版本 1～20（最多 858 字节，邀请两三百字节够用）。照 ISO/IEC 18004 写的，不另装库。

var qrECC = [21]int{0, 7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28, 28}
var qrBlocks = [21]int{0, 1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7, 8}

type qrCode struct {
	n    int
	on   [][]bool
	busy [][]bool // 定位、校准、格式这些固定的格子：不放数据、不盖掩码
}

// 这个版本一共能放多少位（数据加纠错）
func qrRaw(v int) int {
	r := (16*v+128)*v + 64
	if v >= 2 {
		a := v/7 + 2
		r -= (25*a-10)*a - 55
		if v >= 7 {
			r -= 36
		}
	}
	return r
}

func qrMake(text string) (*qrCode, error) {
	data := []byte(text)
	v, room := 0, 0
	for i := 1; i <= 20; i++ {
		room = qrRaw(i)/8 - qrECC[i]*qrBlocks[i]
		head := 4 + 8
		if i >= 10 {
			head = 4 + 16
		}
		if head+len(data)*8 <= room*8 {
			v = i
			break
		}
	}
	if v == 0 {
		return nil, errors.New("内容太长，放不进二维码")
	}
	// 位流：模式 0100、长度、内容、结束、补齐
	var bits []bool
	put := func(x, n int) {
		for i := n - 1; i >= 0; i-- {
			bits = append(bits, x>>i&1 == 1)
		}
	}
	put(4, 4)
	if v >= 10 {
		put(len(data), 16)
	} else {
		put(len(data), 8)
	}
	for _, b := range data {
		put(int(b), 8)
	}
	put(0, min(4, room*8-len(bits)))
	put(0, (8-len(bits)%8)%8)
	for pad := 0xEC; len(bits) < room*8; pad ^= 0xEC ^ 0x11 {
		put(pad, 8)
	}
	bytes := make([]byte, room)
	for i, b := range bits {
		if b {
			bytes[i/8] |= 1 << (7 - i%8)
		}
	}
	q := &qrCode{n: v*4 + 17}
	q.on, q.busy = make([][]bool, q.n), make([][]bool, q.n)
	for i := range q.on {
		q.on[i], q.busy[i] = make([]bool, q.n), make([]bool, q.n)
	}
	q.frame(v)
	q.fill(qrInterleave(bytes, v))
	best, low := 0, 1<<30
	for m := 0; m < 8; m++ { // 八种掩码里挑最好认的
		q.mask(m)
		q.format(m)
		if p := q.penalty(); p < low {
			best, low = m, p
		}
		q.mask(m) // 再盖一次就是去掉
	}
	q.mask(best)
	q.format(best)
	return q, nil
}

// 分块、每块算纠错码，再交错排开
func qrInterleave(data []byte, v int) []byte {
	blocks, ecc, raw := qrBlocks[v], qrECC[v], qrRaw(v)/8
	short, size := blocks-raw%blocks, raw/blocks
	div := qrDivisor(ecc)
	var all [][]byte
	for i, k := 0, 0; i < blocks; i++ {
		n := size - ecc
		if i >= short {
			n++
		}
		d := append([]byte(nil), data[k:k+n]...)
		k += n
		e := qrRemainder(d, div)
		if i < short {
			d = append(d, 0) // 短的补一格，排的时候跳过
		}
		all = append(all, append(d, e...))
	}
	var out []byte
	for i := range all[0] {
		for j := range all {
			if i != size-ecc || j >= short {
				out = append(out, all[j][i])
			}
		}
	}
	return out
}

func qrMul(x, y byte) byte {
	z := 0
	for i := 7; i >= 0; i-- {
		z = z<<1 ^ (z>>7)*0x11D
		z ^= int(y>>i&1) * int(x)
	}
	return byte(z)
}

func qrDivisor(n int) []byte {
	r := make([]byte, n)
	r[n-1] = 1
	root := byte(1)
	for i := 0; i < n; i++ {
		for j := range r {
			r[j] = qrMul(r[j], root)
			if j+1 < n {
				r[j] ^= r[j+1]
			}
		}
		root = qrMul(root, 2)
	}
	return r
}

func qrRemainder(data, div []byte) []byte {
	r := make([]byte, len(div))
	for _, b := range data {
		f := b ^ r[0]
		r = append(r[1:], 0)
		for i := range r {
			r[i] ^= qrMul(div[i], f)
		}
	}
	return r
}

func (q *qrCode) set(x, y int, on bool) { q.on[y][x], q.busy[y][x] = on, true }

// 固定的图案
func (q *qrCode) frame(v int) {
	for i := 0; i < q.n; i++ { // 两条虚线
		q.set(6, i, i%2 == 0)
		q.set(i, 6, i%2 == 0)
	}
	for _, c := range [][2]int{{3, 3}, {q.n - 4, 3}, {3, q.n - 4}} { // 三个角
		for dy := -4; dy <= 4; dy++ {
			for dx := -4; dx <= 4; dx++ {
				d, x, y := max(abs(dx), abs(dy)), c[0]+dx, c[1]+dy
				if x >= 0 && x < q.n && y >= 0 && y < q.n {
					q.set(x, y, d != 2 && d != 4)
				}
			}
		}
	}
	if v >= 2 { // 小方块
		k := v/7 + 2
		step := (v*8 + k*3 + 5) / (k*4 - 4) * 2
		pos := []int{6}
		for p := q.n - 7; len(pos) < k; p -= step {
			pos = append(pos[:1], append([]int{p}, pos[1:]...)...)
		}
		for i, x := range pos {
			for j, y := range pos {
				if i == 0 && j == 0 || i == 0 && j == k-1 || i == k-1 && j == 0 {
					continue
				}
				for dy := -2; dy <= 2; dy++ {
					for dx := -2; dx <= 2; dx++ {
						q.set(x+dx, y+dy, max(abs(dx), abs(dy)) != 1)
					}
				}
			}
		}
	}
	q.format(0) // 先占住位置
	if v >= 7 {
		rem := v
		for i := 0; i < 12; i++ {
			rem = rem<<1 ^ (rem>>11)*0x1F25
		}
		bits := v<<12 | rem
		for i := 0; i < 18; i++ {
			a, b := q.n-11+i%3, i/3
			q.set(a, b, bits>>i&1 == 1)
			q.set(b, a, bits>>i&1 == 1)
		}
	}
}

// 纠错等级（L 是 01）和掩码编号
func (q *qrCode) format(mask int) {
	data := 1<<3 | mask
	rem := data
	for i := 0; i < 10; i++ {
		rem = rem<<1 ^ (rem>>9)*0x537
	}
	bits := (data<<10 | rem) ^ 0x5412
	b := func(i int) bool { return bits>>i&1 == 1 }
	for i := 0; i <= 5; i++ {
		q.set(8, i, b(i))
	}
	q.set(8, 7, b(6))
	q.set(8, 8, b(7))
	q.set(7, 8, b(8))
	for i := 9; i < 15; i++ {
		q.set(14-i, 8, b(i))
	}
	for i := 0; i < 8; i++ {
		q.set(q.n-1-i, 8, b(i))
	}
	for i := 8; i < 15; i++ {
		q.set(8, q.n-15+i, b(i))
	}
	q.set(8, q.n-8, true)
}

// 数据从右下角起，两列两列地蛇形往上往下放
func (q *qrCode) fill(data []byte) {
	i := 0
	for right := q.n - 1; right >= 1; right -= 2 {
		if right == 6 {
			right = 5
		}
		for k := 0; k < q.n; k++ {
			for j := 0; j < 2; j++ {
				x, y := right-j, k
				if (right+1)&2 == 0 {
					y = q.n - 1 - k
				}
				if !q.busy[y][x] && i < len(data)*8 {
					q.on[y][x] = data[i>>3]>>(7-i&7)&1 == 1
					i++
				}
			}
		}
	}
}

func (q *qrCode) mask(m int) {
	for y := range q.on {
		for x := range q.on[y] {
			var hit bool
			switch m {
			case 0:
				hit = (x+y)%2 == 0
			case 1:
				hit = y%2 == 0
			case 2:
				hit = x%3 == 0
			case 3:
				hit = (x+y)%3 == 0
			case 4:
				hit = (x/3+y/2)%2 == 0
			case 5:
				hit = x*y%2+x*y%3 == 0
			case 6:
				hit = (x*y%2+x*y%3)%2 == 0
			case 7:
				hit = ((x+y)%2+x*y%3)%2 == 0
			}
			if hit && !q.busy[y][x] {
				q.on[y][x] = !q.on[y][x]
			}
		}
	}
}

// 越低越好认：长条、方块、黑白不匀都扣分
func (q *qrCode) penalty() int {
	p, dark := 0, 0
	for a := 0; a < q.n; a++ {
		for _, at := range []func(int) bool{func(b int) bool { return q.on[a][b] }, func(b int) bool { return q.on[b][a] }} {
			run := 1
			for b := 1; b < q.n; b++ {
				if at(b) == at(b-1) {
					if run++; run == 5 {
						p += 3
					} else if run > 5 {
						p++
					}
				} else {
					run = 1
				}
			}
			for b := 0; b+10 < q.n; b++ { // 长得像定位角的
				var s [11]bool
				for i := range s {
					s[i] = at(b + i)
				}
				if s == [11]bool{true, false, true, true, true, false, true} || s == [11]bool{4: true, 6: true, 7: true, 8: true, 10: true} {
					p += 40
				}
			}
		}
	}
	for y := 0; y < q.n; y++ {
		for x := 0; x < q.n; x++ {
			c := q.on[y][x]
			if c {
				dark++
			}
			if x > 0 && y > 0 && c == q.on[y][x-1] && c == q.on[y-1][x] && c == q.on[y-1][x-1] {
				p += 3
			}
		}
	}
	return p + abs(dark*20-q.n*q.n*10)/(q.n*q.n)*10
}

// 画成 SVG：四周留四格白边
func (q *qrCode) svg() string {
	var d strings.Builder
	for y := range q.on {
		for x, on := range q.on[y] {
			if on {
				fmt.Fprintf(&d, "M%d %dh1v1h-1z", x+4, y+4)
			}
		}
	}
	return fmt.Sprintf(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 %[1]d %[1]d" shape-rendering="crispEdges"><path fill="#fff" d="M0 0h%[1]dv%[1]dH0z"/><path fill="#000" d="%[2]s"/></svg>`, q.n+8, d.String())
}

func abs(x int) int { return max(x, -x) }
