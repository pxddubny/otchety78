// Диаграмма вариантов использования ЗПОК ( рисуется в Typst, без внешних файлов ).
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
  place(top + left, dx: (x - 2.6) * 1mm, dy: (y - 2.6) * 1mm,
    circle(radius: 2.6mm, stroke: 0.7pt, fill: white))
  seg(x, y + 2.6, x, y + 12)
  seg(x - 5, y + 5.5, x + 5, y + 5.5)
  seg(x, y + 12, x - 4, y + 19)
  seg(x, y + 12, x + 4, y + 19)
  place(top + left, dx: (x - 11) * 1mm, dy: (y + 22) * 1mm,
    box(width: 22mm, text(size: 6pt)[#align(center)[#name]]))
}

#let uc(x, y, w, h, name) = place(
  top + left,
  dx: (x - w / 2) * 1mm,
  dy: (y - h / 2) * 1mm,
  ellipse(width: w * 1mm, height: h * 1mm, fill: white, stroke: 0.6pt)[
    #set text(size: 6.6pt, font: "Times New Roman", hyphenate: false)
    #set par(justify: false, leading: 0.85em, first-line-indent: 0pt)
    #align(center + horizon)[#name]
  ],
)

#let usecase-diagram() = block(width: 165mm, height: 180mm)[
  #set text(font: "Times New Roman", size: 7pt)

  #place(top + left, dx: 22mm, dy: 5mm,
    rect(width: 121mm, height: 170mm, stroke: 0.6pt, fill: none))
  #place(top + left, dx: 22mm, dy: 7mm, box(width: 121mm)[
    #align(center)[#text(size: 8pt, weight: "bold")[Защищённая платформа оперативных коммуникаций]]
  ])

  // Пользователь
  #for y in (20, 38, 56, 74, 92, 110, 128, 146) { seg(16, 40, 30, y) }
  #uc(52, 20, 44, 13, [Зарегистрироваться #linebreak() по приглашению])
  #uc(52, 38, 44, 12, [Привязать устройство #linebreak() и войти])
  #uc(52, 56, 44, 13, [Отправить сообщение #linebreak() и вложение])
  #uc(52, 74, 44, 12, [Создать чат или группу])
  #uc(52, 92, 44, 13, [Управлять участниками #linebreak() и правами])
  #uc(52, 110, 44, 12, [Получать уведомления])
  #uc(52, 128, 44, 13, [Искать по истории #linebreak() на клиенте])
  #uc(52, 146, 44, 12, [Проверить ключ корреспондента])

  // Администратор
  #for y in (29, 47, 65, 83, 101, 119, 137) { seg(149, 40, 120, y) }
  #uc(98, 29, 44, 13, [Рассматривать заявки #linebreak() на регистрацию])
  #uc(98, 47, 44, 12, [Управлять учётными #linebreak() записями])
  #uc(98, 65, 44, 12, [Выдавать приглашения])
  #uc(98, 83, 44, 13, [Просматривать сессии #linebreak() и журнал])
  #uc(98, 101, 44, 13, [Подтверждать действия #linebreak() вторым администратором])
  #uc(98, 119, 44, 13, [Изменять политику #linebreak() безопасности])
  #uc(98, 137, 44, 12, [Отзывать устройства])

  // Держатель аварийного доступа
  #seg(16, 140, 30, 164)
  #uc(52, 164, 44, 10, [Аварийный доступ (break-glass)])

  #actor(11, 30, [Пользователь])
  #actor(154, 30, [Администратор])
  #actor(11, 135, [Держатель #linebreak() аварийного доступа])
]
