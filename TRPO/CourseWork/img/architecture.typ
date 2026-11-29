// Архитектура взаимодействия клиента и сервера ЗПОК.
#let seg(x1, y1, x2, y2) = place(
  top + left,
  dx: x1 * 1mm,
  dy: y1 * 1mm,
  line(start: (0mm, 0mm), end: ((x2 - x1) * 1mm, (y2 - y1) * 1mm),
       stroke: 0.6pt + rgb("#555555")),
)

#let node(x, y, w, h, title, body) = place(
  top + left,
  dx: x * 1mm,
  dy: y * 1mm,
  rect(width: w * 1mm, height: h * 1mm, stroke: 0.7pt,
       fill: rgb("#f6f8fa"))[
    #set text(size: 7pt, font: "Times New Roman", hyphenate: false)
    #set par(justify: false, leading: 0.9em, first-line-indent: 0pt)
    #align(center)[
      #text(size: 7.6pt, weight: "bold")[#title]
      #v(0.5em)
      #body
    ]
  ],
)

#let label(x, y, txt) = place(
  top + left,
  dx: x * 1mm,
  dy: y * 1mm,
  box(width: 34mm, text(size: 6.2pt, font: "Times New Roman")[#align(center)[#txt]]),
)

#let architecture-diagram() = block(width: 165mm, height: 112mm)[
  #set text(font: "Times New Roman", size: 7pt)

  #node(5, 10, 48, 38, [Клиентское приложение (Wails, Go)],
    [Локальная БД SQLite + SQLCipher (STRICT, FTS5); #linebreak()
     ключи личности и чатов; #linebreak()
     шифрование и подпись belT (СТБ 34.101.31); #linebreak()
     поиск по расшифрованной истории])

  #node(65, 10, 46, 38, [Сервер приложения (Go, pgx)],
    [REST/JSON и WebSocket поверх TLS; #linebreak()
     JWT-токены, хэши сессий; #linebreak()
     проверка ролей и прав; #linebreak()
     параметризованные SQL-запросы])

  #node(123, 10, 37, 38, [PostgreSQL 16],
    [26 таблиц, 15 перечисляемых типов; #linebreak()
     ограничения и индексы; #linebreak()
     триггеры и процедуры; #linebreak()
     неизменяемый журнал])

  #node(123, 64, 37, 24, [Файловое хранилище],
    [Содержимое вложений в виде #linebreak() шифртекста; в базе -- только путь и ключ])

  #node(5, 64, 48, 24, [Панель администратора],
    [Заявки, пользователи, приглашения, #linebreak() сессии, журнал, политика безопасности])

  #node(5, 94, 48, 14, [Защищённое хранилище ОС], [Ключ локальной базы клиента])

  #seg(53, 26, 65, 26)
  #label(52, 18, [REST/JSON, WebSocket, TLS])
  #seg(111, 26, 123, 26)
  #label(111, 18, [pgx, SQL])
  #seg(111, 40, 123, 72)
  #seg(53, 75, 65, 43)
  #seg(29, 94, 29, 48)
]
