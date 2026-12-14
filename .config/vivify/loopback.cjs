// Vivify のサーバーは全インターフェイスで待ち受け、ファイルシステム全体を返す。変える設定は無い。
// viv がサーバーを起動するときに --require で読み込み、待ち受けを localhost だけにする
// （viv への組み込みは .config/mise/config.toml の postinstall）。
const { Server } = require("node:net");
const { listen } = Server.prototype;

Server.prototype.listen = function (port, callback) {
  return listen.call(this, { port, host: "localhost" }, callback);
};

// サーバーが起動するブラウザーには引き継がない
delete process.env.NODE_OPTIONS;
