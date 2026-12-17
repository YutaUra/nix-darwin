package main

import (
	"flag"
	"log"
	"net/http"
	"time"
)

func main() {
	root := flag.String("root", "", "配信するディレクトリ")
	state := flag.String("state", "", "閲覧履歴を保存する JSON ファイル")
	listen := flag.String("listen", "127.0.0.1:9340", "待ち受けるアドレス")
	host := flag.String("host", "", "受け付けるホスト名")
	flag.Parse()
	if *host == "" {
		log.Fatal("-host を指定してください")
	}

	handler, err := newServer(*root, *state, time.Now)
	if err != nil {
		log.Fatal(err)
	}
	server := &http.Server{Addr: *listen, Handler: onlyHost(*host, handler), ReadHeaderTimeout: 10 * time.Second}
	log.Fatal(server.ListenAndServe())
}
