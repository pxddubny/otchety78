#import "lib/stp2024.typ"
#show: stp2024.template

#include "Title.typ"

#counter(page).update(2)

#stp2024.full_outline()

= Постановка задачи

Целью лабораторной работы является изучение криптографических хеш-функций, предназначенных для контроля целостности сообщений, а также практическая реализация хеш-функций ГОСТ Р 34.11-2012 (Стрибог) и SHA-1 на языке программирования Go без использования готовых библиотек.

В рамках работы требуется:
- изучить теоретические основы построения криптографических хеш-функций, включая требования необратимости и стойкости к коллизиям;
- реализовать алгоритм хеширования SHA-1 на основе итерационной схемы Меркла -- Дамгарда;
- реализовать алгоритм хеширования ГОСТ Р 34.11-2012 (Стрибог) с длиной дайджеста 256 и 512 бит;
- реализовать программное средство контроля целостности текстовых и бинарных файлов;
- протестировать корректность реализации на контрольных примерах, в том числе на официальных тестовых векторах;

= Краткие теоретические сведения

== Общие сведения

Хеш-функцией называется необратимое преобразование данных, обладающее следующими свойствами:
- на вход алгоритма может поступать двоичный блок данных произвольной длины;
- на выходе алгоритма формируется двоичный блок данных фиксированной длины;
- значения на выходе распределяются по равномерному закону по всему диапазону возможных результатов;
- при изменении хотя бы одного бита входных данных результат меняется существенно, в идеальном случае инвертируется произвольная половина выходных битов;

Основное предназначение хеш-функций в криптографии -- вычисление неподделываемых контрольных сумм документов, то есть контроль целостности. Для этого хеш-функция должна обладать стойкостью к прообразу, стойкостью ко второму прообразу и стойкостью к коллизиям. Стойкость к прообразу означает, что по известному значению хеш-функции вычислительно невозможно найти сообщение с таким значением. Стойкость ко второму прообразу означает невозможность подобрать другое сообщение с той же хеш-суммой для заданного сообщения. Стойкость к коллизиям означает невозможность подобрать два различных сообщения с одинаковой хеш-суммой.

Если перечисленные требования выполняются, хеш-сумма становится уникальной характеристикой документа, что позволяет обнаруживать любые изменения в защищаемых данных.

== Функция сжатия и итерационная схема

Большинство криптографических хеш-функций строится на основе функции сжатия, которая преобразует блок данных фиксированной длины вместе со значением предыдущего блока. Входное сообщение разбивается на блоки одинаковой длины, и они обрабатываются последовательно, а выходом последнего блока является хеш-значение всего сообщения. Такая итерационная схема носит название схемы Меркла -- Дамгарда. Её используют как алгоритм SHA-1, так и алгоритм ГОСТ Р 34.11-2012.

== Алгоритм SHA-1

Алгоритм SHA-1 реализует хеш-функцию на основе функции сжатия. Входами функции сжатия являются блок сообщения длиной 512 бит и выход предыдущего блока, а выходом -- промежуточное значение буфера. Алгоритм создаёт дайджест длиной 160 бит. Работа алгоритма выполняется за следующие шаги.
+ Сообщение дополняется единичным битом, за которым следует минимальное число нулевых битов, так что длина сообщения становится сравнима с 448 по модулю 512.
+ В конец сообщения добавляется 64-битное беззнаковое целое, содержащее исходную длину сообщения в битах до дополнения.
+ Инициализируется буфер из пяти 32-битных регистров фиксированными значениями.
+ Расширенное сообщение разбивается на 512-битные блоки, каждый из которых обрабатывается последовательно.
+ Результатом обработки последнего блока является 160-битный дайджест сообщения.

Буфер хеш-функции состоит из пяти 32-битных регистров, инициализируемых значениями 67452301, EFCDAB89, 98BADCFE, 10325476 и C3D2E1F0. Каждый 512-битный блок обрабатывается в 80 циклических операциях. В каждом цикле используется дополнительная константа Kt, принимающая одно из четырёх значений в зависимости от номера цикла, и элементарная логическая функция ft от трёх 32-битных слов. Значения логических функций приведены в таблице @sha1funcs.

#figure(
  kind: table,
  caption: [Логические функции алгоритма SHA-1],
  table(
    columns: (auto, auto),
    [Номер цикла], [Функция ft],
    [0 <= t <= 19], [(B и C) или (не B и D)],
    [20 <= t <= 39], [B xor C xor D],
    [40 <= t <= 59], [(B и C) или (B и D) или (C и D)],
    [60 <= t <= 79], [B xor C xor D],
  )
) <sha1funcs>

Расширенное сообщение в каждом блоке представляется шестнадцатью 32-битными словами. Первые шестнадцать значений берутся непосредственно из слов текущего блока, а остальные вычисляются побитовым сложением по модулю два слов, сдвинутых на один бит влево. Выход 80-го цикла складывается со значением буфера по модулю 2^32, после чего буфер переходит к обработке следующего блока.

== Алгоритм ГОСТ Р 34.11-2012 (Стрибог)

Алгоритм ГОСТ Р 34.11-2012 обрабатывает сообщение блоками по 512 бит и формирует дайджест длиной 256 или 512 бит. В алгоритме используются следующие вспомогательные преобразования.
+ X-преобразование выполняет побитовое сложение по модулю два двух 512-битных последовательностей.
+ S-преобразование выполняет нелинейную замену каждого байта по фиксированной таблице подстановок пи.
+ P-преобразование выполняет перестановку байт входной последовательности.
+ L-преобразование умножает каждое 64-битное слово на бинарную матрицу A размером 64x64 над полем GF(2).

Основным элементом алгоритма является функция сжатия g, вычисляемая за следующие шаги.
+ Вычисляется значение K как побитовое сложение текущего значения h и счётчика N.
+ К значению K последовательно применяются преобразования S, P и L.
+ Вычисляется значение t как результат функции шифрования E на ключе K и блоке сообщения m.
+ Значение t складывается по модулю два с текущим значением h.
+ Результат складывается по модулю два с блоком m и возвращается как новое значение функции сжатия.

Функция шифрования E выполняет двенадцать раундов. В каждом раунде к состоянию последовательно применяются преобразования S, P и L, после чего формируется временный ключ с помощью функции KeySchedule и состояние складывается по модулю два с этим ключом. Функция KeySchedule обновляет ключ сложением с константой раунда и применением преобразований S, P и L.

При вычислении хеш-функции внутренние переменные h, N и суммарное значение S инициализируются нулями, при этом для 256-битного варианта начальное значение h заполняется единичными байтами. Сообщение обрабатывается с конца: на каждом шаге берутся последние 512 бит, к ним применяется функция сжатия, счётчик N увеличивается на 512, к контрольной сумме прибавляется обработанный блок, а сообщение усекается. После обработки всех блоков выполняется дополнение оставшейся части сообщения единичным битом и нулями, к ней применяются завершающие преобразования функции сжатия, а затем два дополнительных сжатия над счётчиком и контрольной суммой. Для 512-битного варианта результат возвращается полностью, для 256-битного -- усекается до старших 32 байт.

= Ход работы

== Структура программного средства

Реализация выполнена на языке программирования Go. Программа организована в виде набора пакетов. Пакет hash содержит реализации хеш-функций SHA-1 и ГОСТ Р 34.11-2012, пакет config обеспечивает разбор аргументов командной строки, а пакет app выполняет выбранную операцию. Хеш-функции относятся к семейству hash и вызываются через общий интерфейс командной строки наряду с симметричными и асимметричными алгоритмами.

Функции хеширования принимают входные данные в виде среза байт и возвращают дайджест фиксированного размера. Функция SHA1 возвращает массив из двадцати байт, функция Streebog256 -- массив из тридцати двух байт, функция Streebog512 -- массив из шестидесяти четырёх байт. Дайджест выводится в шестнадцатеричном представлении.

== Реализация SHA-1

Алгоритм SHA-1 реализован функцией SHA1. На первом этапе к исходным данным добавляется байт 0x80 и нулевые байты до достижения длины, сравнимой с 56 по модулю 64, после чего добавляется восьмибайтовое представление длины исходного сообщения в битах в порядке от старшего байта к младшему. Дополненное сообщение обрабатывается блоками по 64 байта.

Для каждого блока формируется массив из восьмидесяти 32-битных слов. Первые шестнадцать слов читаются из блока в порядке от старшего байта к младшему, остальные вычисляются как циклический сдвиг влево на один бит суммы по модулю два четырёх слов с фиксированными смещениями. Затем выполняются восемьдесят циклов обработки, в которых логическая функция и константа выбираются в зависимости от номера цикла, а буфер из пяти регистров обновляется. После обработки всех блоков пять регистров записываются в дайджест в порядке от старшего байта к младшему. Для циклических сдвигов используется стандартная функция RotateLeft32.

== Реализация ГОСТ Р 34.11-2012

Алгоритм ГОСТ Р 34.11-2012 реализован функциями Streebog256 и Streebog512, которые вызывают общую функцию streebogBlock. В этой функции выполняется дополнение сообщения, обработка блоков и завершающие сжатия. Сообщение обрабатывается с конца: на каждом шаге выделяется последний блок из шестидесяти четырёх байт, к нему применяется функция сжатия, увеличивается счётчик бит и контрольная сумма, после чего сообщение усекается. Оставшаяся часть дополняется единичным битом и нулями, к ней применяется функция сжатия, а затем выполняются два завершающих сжатия над счётчиком и контрольной суммой.

Функция сжатия compress512 формирует промежуточный ключ как результат преобразования LPS от суммы по модулю два текущего значения и счётчика. Функция шифрования encrypt512 выполняет двенадцать раундов: на каждом раунде ключ обновляется сложением с константой раунда и применением преобразования LPS, а состояние обновляется преобразованием LPS и сложением с ключом. Преобразование lps512 последовательно применяет байтовую подстановку по таблице пи, перестановку байт и умножение на матрицу A. Умножение на матрицу реализовано функцией lTransform, которая для каждого установленного бита слова складывает по модулю два соответствующую строку матрицы. Значения таблицы подстановок, матрицы A и констант раундов заданы в виде массивов, соответствующих стандарту.

Для 256-битного варианта начальное значение заполняется единичными байтами, а результат усекается до старших тридцати двух байт. Правильность обеих реализаций дополнительно проверяется модульными тестами на основе примеров из стандарта RFC 6986.

== Интерфейс командной строки

Работа программы управляется аргументами командной строки. Семейство алгоритмов задаётся флагом family со значением hash. Алгоритм хеширования выбирается флагом hash, который принимает значения sha1, gost3411-256 и gost3411-512. Путь к входному файлу задаётся флагом in, а необязательный путь к файлу дайджеста -- флагом out. У семейства hash отсутствуют ключи и синхропосылки, режим шифрования не задаётся.

Входной файл читается целиком, после чего вычисляется дайджест выбранного размера. Результат выводится в стандартный поток вывода в виде имени алгоритма, двоеточия и шестнадцатеричной строки дайджеста. Если указан флаг out, то в файл записывается только шестнадцатеричная строка без префикса. При некорректном значении флага hash, отсутствии обязательных аргументов или недоступности входного файла выводится сообщение об ошибке, а выполнение завершается с ненулевым кодом возврата.

== Тестирование

Корректность реализации проверяется двумя способами. Модульные тесты пакета hash проверяют внутренние преобразования алгоритма Стрибог и полные дайджесты для обоих размеров на примерах из стандарта RFC 6986. Сценарий test_hash.bash выполняет сквозные проверки: сравнивает значение SHA-1 со значением утилиты sha1sum, сверяет результаты Стрибог с эталонными значениями, проверяет обработку многоблочного ввода, запись дайджеста в файл и обработку ошибочных ситуаций.

= Результаты работы программы

Проверка вычисления хеш-сумм для файла, содержащего строку The quick brown fox jumps over the lazy dog, а также для пустого файла приведена в листинге @listing-usage. Для SHA-1 значение совпадает с результатом утилиты sha1sum, для алгоритма Стрибог значения совпадают с официальными тестовыми векторами.

#stp2024.listing[Вычисление хеш-сумм для тестовых файлов][
```
$ printf 'The quick brown fox jumps over the lazy dog' > fox.txt
$ : > empty.txt
$ ./CipherHub -family hash -hash sha1 -in fox.txt
sha1: 2fd4e1c67a2d28fced849ee1bb76e7391b93eb12
$ ./CipherHub -family hash -hash gost3411-256 -in fox.txt
gost3411-256: 7884152447d8e4e40c087c21458dc8928181839e73a90df94aada774b6e5c740
$ ./CipherHub -family hash -hash gost3411-512 -in fox.txt
gost3411-512: 717de8cc7eda2797ecec0ce49c79c6c61b1bcb86228c0c4c8edb76e53f0e9a0c
              2114051130ac882bf9a833d9eea8ad6b4833f95c8d034cc26914316af884ca68
$ ./CipherHub -family hash -hash sha1 -in empty.txt
sha1: da39a3ee5e6b4b0d3255bfef95601890afd80709
$ ./CipherHub -family hash -hash gost3411-256 -in empty.txt
gost3411-256: bbe19c8d2025d99f943a932a0b365a822aa36a4c479d22cc02c8973e219a533f
```
] <listing-usage>

Проверка на официальных тестовых векторах из стандарта RFC 6986 приведена в листинге @listing-rfc. Первый пример представляет собой одноблочное сообщение длиной 504 бита, второй пример -- многоблочное сообщение длиной 576 бит.

#stp2024.listing[Проверка на тестовых векторах RFC 6986][
```
RFC 6986, пример 1, M1:
  gost3411-512: 486f64c1917879417fef082b3381a4e211c324f074654c38823a7b76f830ad00
                fa1fbae42b1285c0352f227524bc9ab16254288dd6863dccd5b9f54a1ad0541b
  gost3411-256: 00557be5e584fd52a449b16b0251d05d27f94ab76cbaa6da890b59d8ef1e159d
RFC 6986, пример 2, M2:
  gost3411-512: 28fbc9bada033b1460642bdcddb90c3fb3e56c497ccd0f62b8a2ad4935e85f03
                7613966de4ee00531ae60f3b5a47f8dae06915d5f2f194996fcabf2622e6881e
  gost3411-256: 508f7e553c06501d749a66fc28c6cac0b005746d97537fa85d9e40904efed29d
SHA-1:
  "abc"         = a9993e364706816aba3e25717850c26c9cd0d89d
  пустая строка = da39a3ee5e6b4b0d3255bfef95601890afd80709
```
] <listing-rfc>

Обработка ошибочных ситуаций приведена в листинге @listing-errors. При недопустимом значении флага hash и при отсутствии входного файла программа выводит соответствующее сообщение и завершается с ошибкой.

#stp2024.listing[Обработка ошибочных ситуаций][
```
$ ./CipherHub -family hash -hash md5 -in fox.txt
hash must be 'sha1', 'gost3411-256' or 'gost3411-512'
$ ./CipherHub -family hash -hash sha1 -in no_such_file.txt
open no_such_file.txt: no such file or directory
```
] <listing-errors>

#pagebreak()
#stp2024.heading_unnumbered[Заключение]

В ходе выполнения лабораторной работы были изучены криптографические хеш-функции, предназначенные для контроля целостности сообщений, а также принципы построения функций сжатия и итерационной схемы Меркла -- Дамгарда. На языке программирования Go без использования готовых библиотек были реализованы алгоритмы SHA-1 и ГОСТ Р 34.11-2012 (Стрибог) с длиной дайджеста 256 и 512 бит.

Проведённое тестирование подтвердило корректность реализации. Значения SHA-1 совпадают с результатами утилиты sha1sum, а значения алгоритма Стрибог совпадают с официальными тестовыми векторами стандарта RFC 6986, включая одноблочные и многоблочные сообщения. Программа корректно обрабатывает входные файлы произвольной длины и отвергает некорректные аргументы.

Таким образом, поставленные цели и задачи были достигнуты. Реализация хеш-функций позволила получить практический опыт построения криптографических примитивов контроля целостности и понять внутреннее устройство стандартных алгоритмов хеширования.

#stp2024.appendix(type:[обязательное], title:[Листинг программного кода])[

  #stp2024.listing[Реализация алгоритма SHA-1][
```
package hash

import (
	"encoding/binary"
	"math/bits"
)

func SHA1(data []byte) [20]byte {
	var h0, h1, h2, h3, h4 uint32 = 0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0

	msg := append([]byte(nil), data...)
	msg = append(msg, 0x80)
	for len(msg)%64 != 56 {
		msg = append(msg, 0)
	}
	bitsLen := uint64(len(data)) * 8
	msg = append(msg,
		byte(bitsLen>>56), byte(bitsLen>>48), byte(bitsLen>>40), byte(bitsLen>>32),
		byte(bitsLen>>24), byte(bitsLen>>16), byte(bitsLen>>8), byte(bitsLen))

	for off := 0; off < len(msg); off += 64 {
		var w [80]uint32
		for i := 0; i < 16; i++ {
			w[i] = binary.BigEndian.Uint32(msg[off+i*4:])
		}
		for i := 16; i < 80; i++ {
			w[i] = bits.RotateLeft32(w[i-3]^w[i-8]^w[i-14]^w[i-16], 1)
		}

		a, b, c, d, e := h0, h1, h2, h3, h4
		for i := 0; i < 80; i++ {
			var f, k uint32
			switch {
			case i < 20:
				f = (b & c) | (^b & d)
				k = 0x5A827999
			case i < 40:
				f = b ^ c ^ d
				k = 0x6ED9EBA1
			case i < 60:
				f = (b & c) | (b & d) | (c & d)
				k = 0x8F1BBCDC
			default:
				f = b ^ c ^ d
				k = 0xCA62C1D6
			}
			temp := bits.RotateLeft32(a, 5) + f + e + k + w[i]
			e = d
			d = c
			c = bits.RotateLeft32(b, 30)
			b = a
			a = temp
		}
		h0 += a
		h1 += b
		h2 += c
		h3 += d
		h4 += e
	}

	var out [20]byte
	binary.BigEndian.PutUint32(out[0:4], h0)
	binary.BigEndian.PutUint32(out[4:8], h1)
	binary.BigEndian.PutUint32(out[8:12], h2)
	binary.BigEndian.PutUint32(out[12:16], h3)
	binary.BigEndian.PutUint32(out[16:20], h4)
	return out
}
```
  ]

  #stp2024.listing[Реализация алгоритма ГОСТ Р 34.11-2012 (Стрибог)][
```
package hash

import (
	"encoding/binary"
	"encoding/hex"
	"strconv"
	"strings"
)

var streebogPi = [256]byte{
	252, 238, 221, 17, 207, 110, 49, 22, 251, 196, 250, 218, 35, 197, 4, 77,
	233, 119, 240, 219, 147, 46, 153, 186, 23, 54, 241, 187, 20, 205, 95, 193,
	249, 24, 101, 90, 226, 92, 239, 33, 129, 28, 60, 66, 139, 1, 142, 79,
	5, 132, 2, 174, 227, 106, 143, 160, 6, 11, 237, 152, 127, 212, 211, 31,
	235, 52, 44, 81, 234, 200, 72, 171, 242, 42, 104, 162, 253, 58, 206, 204,
	181, 112, 14, 86, 8, 12, 118, 18, 191, 114, 19, 71, 156, 183, 93, 135,
	21, 161, 150, 41, 16, 123, 154, 199, 243, 145, 120, 111, 157, 158, 178, 177,
	50, 117, 25, 61, 255, 53, 138, 126, 109, 84, 198, 128, 195, 189, 13, 87,
	223, 245, 36, 169, 62, 168, 67, 201, 215, 121, 214, 246, 124, 34, 185, 3,
	224, 15, 236, 222, 122, 148, 176, 188, 220, 232, 40, 80, 78, 51, 10, 74,
	167, 151, 96, 115, 30, 0, 98, 68, 26, 184, 56, 130, 100, 159, 38, 65,
	173, 69, 70, 146, 39, 94, 85, 47, 140, 163, 165, 125, 105, 213, 149, 59,
	7, 88, 179, 64, 134, 172, 29, 247, 48, 55, 107, 228, 136, 217, 231, 137,
	225, 27, 131, 73, 76, 63, 248, 254, 141, 83, 170, 144, 202, 216, 133, 97,
	32, 113, 103, 164, 45, 43, 9, 91, 203, 155, 37, 208, 190, 229, 108, 82,
	89, 166, 116, 210, 230, 244, 180, 192, 209, 102, 175, 194, 57, 75, 99, 182,
}

var streebogPerm = func() [64]int {
	var tau [64]int
	for i := 0; i < 8; i++ {
		for j := 0; j < 8; j++ {
			tau[8*i+j] = 8*j + i
		}
	}
	var p [64]int
	for i := 0; i < 64; i++ {
		p[i] = 63 - tau[63-i]
	}
	return p
}()

var streebogA = func() [64]uint64 {
	text := `
8e20faa72ba0b470 47107ddd9b505a38 ad08b0e0c3282d1c d8045870ef14980e
6c022c38f90a4c07 3601161cf205268d 1b8e0b0e798c13c8 83478b07b2468764
a011d380818e8f40 5086e740ce47c920 2843fd2067adea10 14aff010bdd87508
0ad97808d06cb404 05e23c0468365a02 8c711e02341b2d01 46b60f011a83988e
90dab52a387ae76f 486dd4151c3dfdb9 24b86a840e90f0d2 125c354207487869
092e94218d243cba 8a174a9ec8121e5d 4585254f64090fa0 accc9ca9328a8950
9d4df05d5f661451 c0a878a0a1330aa6 60543c50de970553 302a1e286fc58ca7
18150f14b9ec46dd 0c84890ad27623e0 0642ca05693b9f70 0321658cba93c138
86275df09ce8aaa8 439da0784e745554 afc0503c273aa42a d960281e9d1d5215
e230140fc0802984 71180a8960409a42 b60c05ca30204d21 5b068c651810a89e
456c34887a3805b9 ac361a443d1c8cd2 561b0d22900e4669 2b838811480723ba
9bcf4486248d9f5d c3e9224312c8c1a0 effa11af0964ee50 f97d86d98a327728
e4fa2054a80b329c 727d102a548b194e 39b008152acb8227 9258048415eb419d
492c024284fbaec0 aa16012142f35760 550b8e9e21f7a530 a48b474f9ef5dc18
70a6a56e2440598e 3853dc371220a247 1ca76e95091051ad 0edd37c48a08a6d8
07e095624504536c 8d70c431ac02a736 c83862965601dd1b 641c314b2b8ee083
`
	var out [64]uint64
	for i, row := range strings.Fields(text) {
		v, _ := strconv.ParseUint(row, 16, 64)
		out[i] = v
	}
	return out
}()

var streebogC = func() [12][64]byte {
	hexStrs := [...]string{
		"b1085bda1ecadae9ebcb2f81c0657c1f2f6a76432e45d016714eb88d7585c4fc4b7ce09192676901a2422a08a460d31505767436cc744d23dd806559f2a64507",
		"6fa3b58aa99d2f1a4fe39d460f70b5d7f3feea720a232b9861d55e0f16b501319ab5176b12d699585cb561c2db0aa7ca55dda21bd7cbcd56e679047021b19bb7",
		"f574dcac2bce2fc70a39fc286a3d843506f15e5f529c1f8bf2ea7514b1297b7bd3e20fe490359eb1c1c93a376062db09c2b6f443867adb31991e96f50aba0ab2",
		"ef1fdfb3e81566d2f948e1a05d71e4dd488e857e335c3c7d9d721cad685e353fa9d72c82ed03d675d8b71333935203be3453eaa193e837f1220cbebc84e3d12e",
		"4bea6bacad4747999a3f410c6ca923637f151c1f1686104a359e35d7800fffbdbfcd1747253af5a3dfff00b723271a167a56a27ea9ea63f5601758fd7c6cfe57",
		"ae4faeae1d3ad3d96fa4c33b7a3039c02d66c4f95142a46c187f9ab49af08ec6cffaa6b71c9ab7b40af21f66c2bec6b6bf71c57236904f35fa68407a46647d6e",
		"f4c70e16eeaac5ec51ac86febf240954399ec6c7e6bf87c9d3473e33197a93c90992abc52d822c3706476983284a05043517454ca23c4af38886564d3a14d493",
		"9b1f5b424d93c9a703e7aa020c6e41414eb7f8719c36de1e89b4443b4ddbc49af4892bcb929b069069d18d2bd1a5c42f36acc2355951a8d9a47f0dd4bf02e71e",
		"378f5a541631229b944c9ad8ec165fde3a7d3a1b258942243cd955b7e00d0984800a440bdbb2ceb17b2b8a9aa6079c540e38dc92cb1f2a607261445183235adb",
		"abbedea680056f52382ae548b2e4f3f38941e71cff8a78db1fffe18a1b3361039fe76702af69334b7a1e6c303b7652f43698fad1153bb6c374b4c7fb98459ced",
		"7bcd9ed0efc889fb3002c6cd635afe94d8fa6bbbebab076120018021148466798a1d71efea48b9caefbacd1d7d476e98dea2594ac06fd85d6bcaa4cd81f32d1b",
		"378ee767f11631bad21380b00449b17acda43c32bcdf1d77f82012d430219f9b5d80ef9d1891cc86e71da4aa88e12852faf417d5d9b21b9948bc924af11bd720",
	}
	var out [12][64]byte
	for i, s := range hexStrs {
		b, _ := hex.DecodeString(s)
		copy(out[i][:], b)
	}
	return out
}()

func Streebog256(data []byte) [32]byte {
	var out [32]byte
	h := streebogBlock(data, false)
	copy(out[:], h[:32])
	return out
}

func Streebog512(data []byte) [64]byte {
	return streebogBlock(data, true)
}

func streebogBlock(data []byte, full bool) [64]byte {
	var iv [64]byte
	if !full {
		for i := range iv {
			iv[i] = 0x01
		}
	}
	h := iv
	var n, sum [64]byte
	var zero [64]byte

	m := data
	for len(m) >= 64 {
		var blk [64]byte
		copy(blk[:], m[len(m)-64:])
		h = compress512(&h, &n, &blk)
		addAmount(&n, 512)
		addBlock(&sum, &blk)
		m = m[:len(m)-64]
	}

	var blk [64]byte
	r := len(m)
	copy(blk[64-r:], m)
	blk[63-r] = 0x01
	h = compress512(&h, &n, &blk)
	addAmount(&n, uint64(8*r))
	addBlock(&sum, &blk)

	h = compress512(&h, &zero, &n)
	h = compress512(&h, &zero, &sum)
	return h
}

func compress512(h, n, m *[64]byte) [64]byte {
	var x [64]byte
	for i := range x {
		x[i] = h[i] ^ n[i]
	}
	k := lps512(&x)
	t := encrypt512(&k, m)
	var out [64]byte
	for i := range out {
		out[i] = t[i] ^ h[i] ^ m[i]
	}
	return out
}

func encrypt512(k, m *[64]byte) [64]byte {
	var state [64]byte
	for i := range state {
		state[i] = k[i] ^ m[i]
	}
	key := *k
	for i := 1; i <= 12; i++ {
		var kx [64]byte
		for j := range kx {
			kx[j] = key[j] ^ streebogC[i-1][j]
		}
		key = lps512(&kx)
		state = lps512(&state)
		for j := range state {
			state[j] ^= key[j]
		}
	}
	return state
}

func lps512(a *[64]byte) [64]byte {
	var s [64]byte
	for i := 0; i < 64; i++ {
		s[i] = streebogPi[a[i]]
	}
	var p [64]byte
	for i := 0; i < 64; i++ {
		p[i] = s[streebogPerm[i]]
	}
	var out [64]byte
	for w := 0; w < 8; w++ {
		v := binary.BigEndian.Uint64(p[w*8:])
		binary.BigEndian.PutUint64(out[w*8:], lTransform(v))
	}
	return out
}

func lTransform(w uint64) uint64 {
	var c uint64
	for k := 0; k < 64; k++ {
		if w&(1<<uint(k)) != 0 {
			c ^= streebogA[63-k]
		}
	}
	return c
}

func addAmount(x *[64]byte, amount uint64) {
	var carry uint64 = amount
	for i := 63; i >= 0 && carry != 0; i-- {
		s := uint64(x[i]) + carry
		x[i] = byte(s)
		carry = s >> 8
	}
}

func addBlock(x, b *[64]byte) {
	var carry uint
	for i := 63; i >= 0; i-- {
		s := uint(x[i]) + uint(b[i]) + carry
		x[i] = byte(s)
		carry = uint(s >> 8)
	}
}
```
  ]

  #stp2024.listing[Модульные тесты хеш-функций][
```
package hash

import (
	"bytes"
	"encoding/hex"
	"strings"
	"testing"
)

func TestSHA1Vectors(t *testing.T) {
	vectors := []struct {
		name string
		in   string
		want string
	}{
		{"empty", "", "da39a3ee5e6b4b0d3255bfef95601890afd80709"},
		{"abc", "abc", "a9993e364706816aba3e25717850c26c9cd0d89d"},
		{"quick brown fox", "The quick brown fox jumps over the lazy dog", "2fd4e1c67a2d28fced849ee1bb76e7391b93eb12"},
		{"55-byte message", "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq", "84983e441c3bd26ebaae4aa1f95129e5e54670f1"},
		{"63-byte message", strings.Repeat("a", 63), "03f09f5b158a7a8cdad920bddc29b81c18a551f5"},
		{"64-byte message", strings.Repeat("b", 64), "9d682ff9a7018603023176b8c12926c6a15510ee"},
		{"1 000 000 a's", strings.Repeat("a", 1000000), "34aa973cd4c4daa4f61eeb2bdbad27316534016f"},
	}
	for _, v := range vectors {
		got := SHA1([]byte(v.in))
		if hex.EncodeToString(got[:]) != v.want {
			t.Errorf("%s: got %x want %s", v.name, got, v.want)
		}
	}
}

func TestStreebogLTransform(t *testing.T) {
	type tc struct {
		in   uint64
		want uint64
	}
	cases := []tc{
		{0xfcfcfcfcfcfcfcfc, 0xb383fc2eced4a574},
		{0xeeeeeeeeeeeeeeee, 0x23c5ee40b07b5f15},
	}
	for _, c := range cases {
		if got := lTransform(c.in); got != c.want {
			t.Errorf("lTransform(%#x) = %#x, want %#x", c.in, got, c.want)
		}
	}
}

func TestStreebogLPS(t *testing.T) {
	var zero, ones, got [64]byte
	for i := range ones {
		ones[i] = 0x01
	}
	for i, want := range []byte{
		0xb3, 0x83, 0xfc, 0x2e, 0xce, 0xd4, 0xa5, 0x74,
	} {
		got = lps512(&zero)
		if got[i] != want {
			t.Fatalf("LPS(0): byte %d = %#x, want %#x", i, got[i], want)
		}
	}
	for i, want := range []byte{
		0x23, 0xc5, 0xee, 0x40, 0xb0, 0x7b, 0x5f, 0x15,
	} {
		got = lps512(&ones)
		if got[i] != want {
			t.Fatalf("LPS(0x01^64): byte %d = %#x, want %#x", i, got[i], want)
		}
	}
}

func TestStreebogRFC6986Example1(t *testing.T) {
	m1, err := hex.DecodeString("323130393837363534333231303938373635343332313039383736353433323130393837363534333231303938373635343332313039383736353433323130")
	if err != nil {
		t.Fatal(err)
	}
	s512 := Streebog512(m1)
	want512, _ := hex.DecodeString("486f64c1917879417fef082b3381a4e211c324f074654c38823a7b76f830ad00fa1fbae42b1285c0352f227524bc9ab16254288dd6863dccd5b9f54a1ad0541b")
	if !bytes.Equal(s512[:], want512) {
		t.Errorf("H512(M1) = %x", s512)
	}
	s256 := Streebog256(m1)
	want256, _ := hex.DecodeString("00557be5e584fd52a449b16b0251d05d27f94ab76cbaa6da890b59d8ef1e159d")
	if !bytes.Equal(s256[:], want256) {
		t.Errorf("H256(M1) = %x", s256)
	}
}

func TestStreebogRFC6986Example2(t *testing.T) {
	m2, err := hex.DecodeString(
		"fbe2e5f0eee3c820fbeafaebef20fffbf0e1e0f0f520e0ed20e8ece0ebe5f0f2f1" +
			"20fff0eeec20f120faf2fee5e2202ce8f6f3ede220e8e6eee1e8f0f2d1202ce8f0f2e5e" +
			"220e5d1")
	if err != nil {
		t.Fatal(err)
	}
	s512 := Streebog512(m2)
	want512, _ := hex.DecodeString("28fbc9bada033b1460642bdcddb90c3fb3e56c497ccd0f62b8a2ad4935e85f037613966de4ee00531ae60f3b5a47f8dae06915d5f2f194996fcabf2622e6881e")
	if !bytes.Equal(s512[:], want512) {
		t.Errorf("H512(M2) = %x", s512)
	}
	s256 := Streebog256(m2)
	want256, _ := hex.DecodeString("508f7e553c06501d749a66fc28c6cac0b005746d97537fa85d9e40904efed29d")
	if !bytes.Equal(s256[:], want256) {
		t.Errorf("H256(M2) = %x", s256)
	}
}

func TestStreebogEmpty(t *testing.T) {
	want512, _ := hex.DecodeString("8a1a1c4cbf909f8ecb81cd1b5c713abad26a4cac2a5fda3ce86e352855712f36a7f0be98eb6cf51553b507b73a87e97946aebc29859255049f86aa09a25d948e")
	if got := Streebog512(nil); !bytes.Equal(got[:], want512) {
		t.Errorf("H512(empty) = %x", got)
	}
	want256, _ := hex.DecodeString("bbe19c8d2025d99f943a932a0b365a822aa36a4c479d22cc02c8973e219a533f")
	if got := Streebog256(nil); !bytes.Equal(got[:], want256) {
		t.Errorf("H256(empty) = %x", got)
	}
}

func TestStreebogQuickBrownFox(t *testing.T) {
	fox := []byte("The quick brown fox jumps over the lazy dog")
	want512, _ := hex.DecodeString("717de8cc7eda2797ecec0ce49c79c6c61b1bcb86228c0c4c8edb76e53f0e9a0c2114051130ac882bf9a833d9eea8ad6b4833f95c8d034cc26914316af884ca68")
	if got := Streebog512(fox); !bytes.Equal(got[:], want512) {
		t.Errorf("H512(fox) = %x", got)
	}
	want256, _ := hex.DecodeString("7884152447d8e4e40c087c21458dc8928181839e73a90df94aada774b6e5c740")
	if got := Streebog256(fox); !bytes.Equal(got[:], want256) {
		t.Errorf("H256(fox) = %x", got)
	}
}

func TestStreebogABC(t *testing.T) {
	want512, _ := hex.DecodeString("ccf58ecafefa63f9dcd5aea122c16d0fbcbd6c5701c62c01e6e3a3e58dd31eb108643f2063428c7b914a0aaae9f1a9dd15aa8b9e507cbb84be8b16fa2da381fd")
	if got := Streebog512([]byte("abc")); !bytes.Equal(got[:], want512) {
		t.Errorf("H512(abc) = %x", got)
	}
	want256, _ := hex.DecodeString("b2fd82456abac138932d3e9c70b8e0f6852c2148229a33c5a4180eb98e99cf10")
	if got := Streebog256([]byte("abc")); !bytes.Equal(got[:], want256) {
		t.Errorf("H256(abc) = %x", got)
	}
}

func TestStreebogMultiBlock(t *testing.T) {
	data := make([]byte, 4096+7)
	for i := range data {
		data[i] = byte(i * 31)
	}
	h := Streebog512(data)
	k := Streebog512(append(data[:4096], data[4096:]...))
	if !bytes.Equal(h[:], k[:]) {
		t.Error("inconsistent result on split re-append")
	}
	d := Streebog512(append([]byte(nil), data...))
	if h != d {
		t.Error("inconsistent result across copies")
	}
}
```
  ]

  #stp2024.listing[Разбор аргументов командной строки (фрагмент пакета config)][
```
func Parse(args []string) (*Config, error) {
	mode := flag.String("mode", "", "encrypt or decrypt")
	family := flag.String("family", "sym", "crypto family: sym, asym or hash")
	input := flag.String("in", "", "input file path")
	output := flag.String("out", "", "output file path")

	blockCipher := flag.String("blockCipher", "", "block cipher: magma or belt")
	algorithm := flag.String("algorithm", "", "algorithm: ecb, gamma, cfb (sym); rabin, mceliece (asym)")
	hashAlgo := flag.String("hash", "", "hash algorithm: sha1, gost3411-256, gost3411-512 (hash family)")
	keyHex := flag.String("key", "", "256-bit key in hex (INSECURE, use -keyFile or -genKey instead)")
	keyFile := flag.String("keyFile", "", "path to file containing the key (hex or raw 32 bytes)")
	genKey := flag.String("genKey", "", "generate a random key and save it to the specified file")
	ivHex := flag.String("iv", "", "IV in hex (required for gamma/cfb)")
	ivFile := flag.String("ivFile", "", "path to file containing the IV (hex or raw)")
	genIv := flag.String("genIv", "", "generate a random IV and save to the specified file")
	mac := flag.Bool("mac", false, "compute MAC (имитовставка) of the plaintext (magma only)")

	pubKey := flag.String("pubKey", "", "path to the Rabin public key file (for encryption)")
	privKey := flag.String("privKey", "", "path to the Rabin private key file (for decryption)")
	bits := flag.Int("bits", defaultRabinBits, "Rabin key size in bits (used with -genKey)")

	flag.Parse()

	if *mode != "encrypt" && *mode != "decrypt" && Family(*family) != FamilyHash {
		return nil, errors.New("mode must be 'encrypt' or 'decrypt'")
	}

	if *input == "" || (*output == "" && Family(*family) != FamilyHash) {
		return nil, errors.New("-in and -out are required")
	}

	if Family(*family) != FamilyHash {
		if *mode == "decrypt" && *genKey != "" {
			return nil, errors.New("genKey cannot be used in decrypt mode: keys are only generated for encryption, use -key/-keyFile (sym) or -privKey (asym) to decrypt")
		}

		if *mode == "decrypt" && *genIv != "" {
			return nil, errors.New("genIv cannot be used in decrypt mode: IVs are only generated for encryption, use -iv or -ivFile to decrypt")
		}
	}

	switch Family(*family) {
	case FamilySym:
		return parseSym(*mode, *blockCipher, *algorithm, *keyHex, *keyFile, *genKey, *ivHex, *ivFile, *genIv, *mac, *input, *output)
	case FamilyAsym:
		return parseAsym(*mode, *pubKey, *privKey, *genKey, *bits, *algorithm, *input, *output)
	case FamilyHash:
		return parseHash(*hashAlgo, *input, *output)
	default:
		return nil, fmt.Errorf("family must be 'sym', 'asym' or 'hash', got %q", *family)
	}
}

func parseHash(hashAlgo, input, output string) (*Config, error) {
	if hashAlgo != "sha1" && hashAlgo != "gost3411-256" && hashAlgo != "gost3411-512" {
		return nil, errors.New("hash must be 'sha1', 'gost3411-256' or 'gost3411-512'")
	}
	return &Config{
		Family:   FamilyHash,
		HashAlgo: hashAlgo,
		Input:    input,
		Output:   output,
	}, nil
}

// internal/config/config.go
type Family string

const (
	FamilySym  Family = "sym"
	FamilyAsym Family = "asym"
	FamilyHash Family = "hash"
)

type Config struct {
	Family    Family
	Mode      string
	Algorithm string
	HashAlgo  string
	Input     string
	Output    string
	MAC       bool

	BlockCipher sym.BlockCipher
	Key         []byte
	Iv          []byte

	PublicKey  asym.PublicKey
	PrivateKey asym.PrivateKey
}
```
  ]

  #stp2024.listing[Обработка операций хеширования (фрагмент пакета app)][
```
func Run(cfg *config.Config) (*uint32, error) {
	switch cfg.Family {
	case config.FamilySym:
		return runSym(cfg)
	case config.FamilyAsym:
		return runAsym(cfg)
	case config.FamilyHash:
		return runHash(cfg)
	default:
		return nil, errors.New("unknown crypto family: " + string(cfg.Family))
	}
}

func runHash(cfg *config.Config) (*uint32, error) {
	data, err := readFile(cfg.Input)
	if err != nil {
		return nil, err
	}

	var digest []byte
	name := cfg.HashAlgo
	switch cfg.HashAlgo {
	case "sha1":
		d := hash.SHA1(data)
		digest = d[:]
	case "gost3411-256":
		d := hash.Streebog256(data)
		digest = d[:]
	case "gost3411-512":
		d := hash.Streebog512(data)
		digest = d[:]
	}

	if cfg.Output != "" {
		if err := writeFile(cfg.Output, []byte(hex.EncodeToString(digest)+"\n")); err != nil {
			return nil, err
		}
	}
	fmt.Fprintf(os.Stdout, "%s: %s\n", name, hex.EncodeToString(digest))
	return nil, nil
}

func readFile(name string) ([]byte, error) {
	f, err := os.Open(name)
	if err != nil {
		return nil, err
	}

	defer f.Close()

	return io.ReadAll(f)
}

func writeFile(name string, data []byte) error {
	return os.WriteFile(name, data, 0644)
}
```
  ]

  #stp2024.listing[Точка входа программы][
```
package main

import (
	"fmt"
	"os"

	"github.com/pxddubny/CipherHub/internal/app"
	"github.com/pxddubny/CipherHub/internal/config"
)

func main() {
	mac, err := run(os.Args[1:])
	if err != nil {
		fmt.Println(err)
		os.Exit(1)
	}

	if mac != nil {
		fmt.Printf("MAC: 0x%08X\n", *mac)
	}
}

func run(args []string) (*uint32, error) {
	cfg, err := config.Parse(args)
	if err != nil {
		return nil, err
	}

	return app.Run(cfg)
}
```
  ]
]
