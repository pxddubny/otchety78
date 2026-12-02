{ pkgs ? import <nixpkgs> {} }:

# Запуск: cd demo && nix-shell
# При входе в оболочку автоматически поднимается веб-демо на http://127.0.0.1:8765
pkgs.mkShell {
  buildInputs = with pkgs; [
    postgresql_16
    python3
    python3Packages.psycopg2
    python3Packages.flask
  ];

  shellHook = ''
    DEMO_DIR="$PWD"
    if [ -f "$DEMO_DIR/app.py" ]; then
      PIDFILE="$DEMO_DIR/demo-server.pid"
      if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
        echo "Демо уже запущено: http://127.0.0.1:8765"
      else
        (
          cd "$DEMO_DIR" || exit 1
          python3 app.py >demo-server.log 2>&1 &
          echo $! >demo-server.pid
        )
        sleep 2
        echo "Демо ЗПОК: http://127.0.0.1:8765  (лог: demo-server.log)"
      fi
    else
      echo "Запустите nix-shell из каталога demo/"
    fi
  '';
}
