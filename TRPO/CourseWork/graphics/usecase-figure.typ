// Экспорт диаграммы вариантов использования в PNG для плаката.
// Команда из каталога CourseWork:
//   typst compile --root . --font-path /run/current-system/sw/share/fonts \
//     --format png --ppi 600 graphics/usecase-figure.typ graphics/out/usecase-diagram.png
#import "../img/usecase.typ": usecase-diagram

#set page(width: 165mm, height: 180mm, margin: 0mm, fill: white)
#usecase-diagram()
