#set page(width: 12cm, height: 13.6cm, margin: 0.4cm)
#set text(size: 9pt, font: "Liberation Serif")

#let main-w = 7cm
#let main-h = 0.95cm
#let bx = 6cm
#let branch-w = 3.15cm
#let branch-h = 1.15cm

#let mbox(y, label) = place(
  dx: bx - main-w / 2, dy: y,
  box(
    width: main-w, height: main-h,
    stroke: 0.8pt + black, radius: 2pt, fill: white,
    align(center + horizon, label),
  ),
)

#let capbox(y, label) = place(
  dx: bx - main-w / 2, dy: y,
  box(
    width: main-w, height: main-h,
    stroke: 0.8pt + black, radius: 0.5cm, fill: white,
    align(center + horizon, label),
  ),
)

#let bbox(cx, y, label) = place(
  dx: cx - branch-w / 2, dy: y,
  box(
    width: branch-w, height: branch-h,
    stroke: 0.8pt + black, radius: 2pt, fill: white,
    align(center + horizon, label),
  ),
)

#let seg(x1, y1, x2, y2, arrow: false) = {
  place(line(start: (x1, y1), end: (x2, y2), stroke: 0.8pt))
  if arrow {
    place(
      dx: x2 - 0.09cm, dy: y2 - 0.18cm,
      polygon(fill: black, (0cm, 0cm), (0.18cm, 0cm), (0.09cm, 0.18cm)),
    )
  }
}

#box(width: 12cm, height: 13.2cm)[
  #capbox(0cm)[Начало]
  #mbox(1.35cm)[Разбор аргументов командной строки]
  #mbox(2.7cm)[Чтение входного файла целиком]
  #mbox(4.05cm)[Выбор хеш-функции]

  #bbox(1.925cm, 5.45cm)[SHA-1]
  #bbox(6cm, 5.45cm)[Стрибог-256]
  #bbox(10.075cm, 5.45cm)[Стрибог-512]

  #mbox(6.95cm)[Дополнение сообщения и разбиение на 512-битные блоки]
  #mbox(8.3cm)[Вычисление сжимающей функции для каждого блока]
  #mbox(9.65cm)[Формирование дайджеста фиксированной длины]
  #mbox(11cm)[Вывод дайджеста и запись в файл при указании -out]
  #capbox(12.35cm)[Конец]

  #seg(bx, 0.95cm, bx, 1.35cm, arrow: true)
  #seg(bx, 2.3cm, bx, 2.7cm, arrow: true)
  #seg(bx, 3.65cm, bx, 4.05cm, arrow: true)

  #seg(bx, 5cm, bx, 5.2cm)
  #seg(1.925cm, 5.2cm, 10.075cm, 5.2cm)
  #seg(1.925cm, 5.2cm, 1.925cm, 5.45cm, arrow: true)
  #seg(6cm, 5.2cm, 6cm, 5.45cm, arrow: true)
  #seg(10.075cm, 5.2cm, 10.075cm, 5.45cm, arrow: true)

  #seg(1.925cm, 6.6cm, 1.925cm, 6.8cm)
  #seg(6cm, 6.6cm, 6cm, 6.8cm)
  #seg(10.075cm, 6.6cm, 10.075cm, 6.8cm)
  #seg(1.925cm, 6.8cm, 10.075cm, 6.8cm)
  #seg(6cm, 6.8cm, 6cm, 6.95cm, arrow: true)

  #seg(bx, 7.9cm, bx, 8.3cm, arrow: true)
  #seg(bx, 9.25cm, bx, 9.65cm, arrow: true)
  #seg(bx, 10.6cm, bx, 11cm, arrow: true)
  #seg(bx, 11.95cm, bx, 12.35cm, arrow: true)
]
