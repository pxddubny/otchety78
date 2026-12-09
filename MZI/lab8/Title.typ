#import "lib/stp2024.typ"
#show: stp2024.template

#let CHANGE_ME(arg) = {
  text(fill:red, arg)
}

#align(center)[
  #set text(hyphenate:false)
  #set par(justify: false)
  Министерство образования Республики Беларусь
  
  Учреждение образования
  "Белорусский государственный университет информатики и радиоэлектроники"
]

#align(left)[
  #set par(first-line-indent: 0pt)
  #v(1.15em)
  #v(1.15em)
  #v(1.15em)
  Факультет компьютерных систем и сетей
  #v(1.15em)
  Кафедра информатики
  #v(1.15em)
  Дисциплина: Методы защиты информации
]


#v(3em)

#align(center)[
  #set text(hyphenate:false)
  #set par(justify: false)
  ОТЧЁТ

  к лабораторной работе №8
  
  на тему
  #v(1.15em)
  
  #upper(
    [*Стеганография. Сокрытие сообщений в JPEG-изображениях в частотной области*]
  )
]

#v(13em)

#align(right)[
  Выполнил: студент гр.353505
  
  Поддерегин И.Е.

  Проверил: ассистент кафедры информатики

  Поляков К. Б.
]


#v(11em)


#align(center)[
  Минск 2026
]
