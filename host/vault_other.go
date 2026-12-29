//go:build !windows && !darwin

package main

func vaultLock([]byte) (string, error) { return "", errNoVault }
func vaultOpen(string) ([]byte, error) { return nil, errNoVault }
