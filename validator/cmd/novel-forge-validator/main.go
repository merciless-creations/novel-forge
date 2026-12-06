package main

import (
	"os"

	"github.com/merciless-creations/novel-forge/validator/internal/cli"
)

func main() {
	os.Exit(cli.Run(os.Args[1:], os.Stdout, os.Stderr))
}
