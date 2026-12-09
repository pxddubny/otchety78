// Плакат А4: лицевая сторона -- диаграмма, обратная -- только основная надпись.
// Внешней рамки нет; диаграмма берётся из PNG, а не из SVG.
#import "config.typ": poster-back

// Лицевая сторона.
#set page(paper: "a4", margin: 0mm)
#place(center + horizon, image("out/usecase-diagram.png", width: 190mm))
#pagebreak(weak: true)

// Обратная сторона: таблица основной надписи без рамки.
#poster-back(
  "БГУИР.05061202.013.02",
  "Диаграмма вариантов использования ЗПОК",
  "UML usecase диаграмма",
  caption-left: true,
)
