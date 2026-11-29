#let seg(x1, y1, x2, y2) = place(
  top + left,
  dx: x1 * 1mm,
  dy: y1 * 1mm,
  line(
    start: (0mm, 0mm),
    end: ((x2 - x1) * 1mm, (y2 - y1) * 1mm),
    stroke: 0.5pt + rgb("#666666"),
  ),
)

#let actor(x, y, name) = {
  place(
    top + left,
    dx: (x - 2.6) * 1mm,
    dy: (y - 2.6) * 1mm,
    circle(radius: 2.6mm, stroke: 0.7pt, fill: white),
  )
  seg(x, y + 2.6, x, y + 12)
  seg(x - 5, y + 5.5, x + 5, y + 5.5)
  seg(x, y + 12, x - 4, y + 19)
  seg(x, y + 12, x + 4, y + 19)
  place(
    top + left,
    dx: (x - 10) * 1mm,
    dy: (y + 22) * 1mm,
    box(width: 20mm, text(size: 6.2pt)[#align(center)[#name]]),
  )
}

#let uc(x, y, w, h, name) = place(
  top + left,
  dx: (x - w / 2) * 1mm,
  dy: (y - h / 2) * 1mm,
  ellipse(width: w * 1mm, height: h * 1mm, fill: white, stroke: 0.6pt)[
    #set text(size: 6.8pt, font: "Times New Roman", hyphenate: false)
    #set par(justify: false, leading: 0.9em, first-line-indent: 0pt)
    #align(center + horizon)[#name]
  ],
)

#let usecase-diagram() = block(width: 165mm, height: 155mm)[
  #set text(font: "Times New Roman", size: 7pt)

  // Граница системы
  #place(
    top + left,
    dx: 22mm,
    dy: 5mm,
    rect(width: 121mm, height: 145mm, stroke: 0.6pt, fill: none),
  )
  #place(top + left, dx: 22mm, dy: 7mm, box(width: 121mm)[
    #align(center)[
      #text(size: 8pt, weight: "bold")[Защищённая платформа оперативных коммуникаций]
    ]
  ])

  // Связи актёров с вариантами использования
  #for y in (20, 38, 56, 74, 92, 110, 128) {
    seg(16, 40, 30, y)
  }
  #for y in (29, 47, 65, 83, 101) {
    seg(149, 40, 120, y)
  }

  // Варианты использования: пользователь
  #uc(52, 20, 44, 14, [Подать заявку #linebreak() на регистрацию])
  #uc(52, 38, 44, 12, [Войти в систему])
  #uc(52, 56, 44, 14, [Отправлять сообщения #linebreak() и вложения])
  #uc(52, 74, 44, 14, [Создать чат #linebreak() или группу])
  #uc(52, 92, 44, 14, [Управлять участниками #linebreak() и правами])
  #uc(52, 110, 44, 12, [Получать уведомления])
  #uc(52, 128, 44, 14, [Искать по истории #linebreak() сообщений])

  // Варианты использования: администратор
  #uc(98, 29, 44, 14, [Рассматривать заявки #linebreak() на регистрацию])
  #uc(98, 47, 44, 14, [Управлять учётными #linebreak() записями])
  #uc(98, 65, 44, 12, [Управлять приглашениями])
  #uc(98, 83, 44, 14, [Просматривать сессии #linebreak() и журнал])
  #uc(98, 101, 44, 14, [Контролировать #linebreak() состояние сервера])

  // Актёры
  #actor(11, 30, [Пользователь])
  #actor(154, 30, [Администратор])
]

