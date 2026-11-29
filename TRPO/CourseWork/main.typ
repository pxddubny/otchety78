#import "lib/stp2024.typ"
#show: stp2024.template
#include "Title.typ"
#import "zadanie_content.typ": zadanie-sheet
#pagebreak()
#counter(page).update(1)
#zadanie-sheet()
#counter(page).update(2)
#stp2024.full_outline()
#include "sections/01_vvedenie.typ"
#include "sections/02_analiz.typ"
#include "sections/03_trebovaniya.typ"
#include "sections/04_infomodel.typ"
#include "sections/05_deploy.typ"
#include "sections/06_user.typ"
#include "sections/07_zakluchenie.typ"
#bibliography("bibliography.bib")
#include "sections/08_appendix.typ"
#pagebreak()
#include "vedomost.typ"
