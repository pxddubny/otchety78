#import "lib/stp2024.typ"
#show: stp2024.template
#show table: set text(size: 10pt)

#include "Title.typ"

#counter(page).update(2)

#stp2024.full_outline()

#include "sections/01_vvedenie.typ"

#include "sections/02_analiz.typ"

#include "sections/03_trebovaniya.typ"

#include "sections/04_infomodel.typ"

// #include "sections/05_razvertyvanie.typ"

// #include "sections/06_rukovodstvo.typ"

// #include "sections/07_zakluchenie.typ"

#bibliography("bibliography.bib")

// #include "sections/08_prilozhenie.typ"

// #include "sections/09_vedomost.typ"
