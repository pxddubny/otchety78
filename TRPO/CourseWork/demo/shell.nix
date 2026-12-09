{ pkgs ? import <nixpkgs> {} }:

# Запуск: cd demo && nix-shell
# При входе в оболочку автоматически поднимается веб-демо на http://127.0.0.1:8765
pkgs.mkShell {
  buildInputs = with pkgs; [
    postgresql_16
    python3
    python3Packages.psycopg2
    python3Packages.flask
    # Графические клиенты для просмотра демонстрационных баз.
    pgadmin4
    dbeaver-bin
    sqlitebrowser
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
        echo "PostgreSQL для GUI: 127.0.0.1:55432, БД zpok_demo, пользователь postgres (trust)"
        echo "SQLite для GUI: $DEMO_DIR/.runtime/zpok_client_<login>.db"
        echo "  (файл текущего пользователя показан на вкладке «База данных → Обзор»)"
        echo "Клиенты: pgadmin4 | dbeaver | sqlitebrowser"
      fi
    else
      echo "Запустите nix-shell из каталога demo/"
    fi
  '';
}
