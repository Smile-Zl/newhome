//go:build !windows

package main

func readable(b []byte) string { return string(b) }
