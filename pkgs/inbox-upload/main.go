package main

import (
	"flag"
	"log"
	"net/http"
	"os/exec"
	"time"
)

func main() {
	root := flag.String("root", "", "受け取ったファイルを置くディレクトリ")
	listen := flag.String("listen", "127.0.0.1:9341", "待ち受けるアドレス")
	host := flag.String("host", "", "受け付けるホスト名")
	login := flag.String("allow-login", "", "送ってよい Tailscale のログイン名")
	heifDec := flag.String("heif-dec", "heif-dec", "HEIC を JPEG にする libheif の heif-dec")
	maxMiB := flag.Int64("max-mib", 200, "1 ファイルの上限（MiB）")
	flag.Parse()
	if *root == "" || *host == "" || *login == "" {
		log.Fatal("-root・-host・-allow-login を指定してください")
	}

	handler := newServer(config{
		Root:         *root,
		Host:         *host,
		AllowedLogin: *login,
		MaxBytes:     *maxMiB << 20,
		ConvertHEIC: func(src, dst string) error {
			out, err := exec.Command(*heifDec, "--quiet", "--quality", "90", src, dst).CombinedOutput()
			if err != nil {
				log.Printf("heif-dec: %s", out)
			}
			return err
		},
		Now: time.Now,
	})
	server := &http.Server{Addr: *listen, Handler: handler, ReadHeaderTimeout: 10 * time.Second}
	log.Fatal(server.ListenAndServe())
}
