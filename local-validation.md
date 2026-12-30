# ローカル検証結果

Linuxのシステム libarchive を用いて、同梱Cソースの解凍関数をコンパイル・検証:
- 正常なZIPおよび複数のファイルとフォルダ: PASS
- 上位階層へのパストラバーサル: 拒否 PASS
- 絶対パス: 拒否 PASS
- 展開容量上限: PASS
- キャンセル: PASS
- シンボリックリンク: 拒否 PASS

iOS向けのSwiftコード・Xcodeビルド・RAR/7z実ファイル、音声バックグラウンド再生、署名・インストール: 未検証。
GitHub ActionsでQueueTests.swiftをコンパイルして実行し、続けてXcodeビルドを行う予定。
