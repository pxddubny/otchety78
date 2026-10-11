#import "lib/stp2024.typ"
#show: stp2024.template

#include "Title.typ"

#counter(page).update(2)

#stp2024.full_outline()

= Постановка задачи

Целью лабораторной работы является изучение асимметричной криптографии на основе теории алгебраического кодирования, а именно криптосистемы Мак-Элиса, построенной на использовании кодов Гоппы, а также практическая реализация криптостойкого программного средства шифрования и расшифрования текстовых файлов на языке программирования Go.

В рамках работы требуется:
- изучить теоретические основы криптосистемы Мак-Элиса, включая процедуры генерации ключей, шифрования и расшифрования;
- реализовать генерацию открытого и закрытого ключей на основе двоичных линейных кодов;
- реализовать программное средство шифрования и расшифрования текстовых файлов;
- протестировать корректность реализации на примерах шифрования и расшифрования данных.

= Краткие теоретические сведения

== Общие сведения

Криптосистема Мак-Элиса -- криптографическая система с открытыми ключами, разработанная в 1978 году Робертом Мак-Элисом на основе теории алгебраического кодирования. Это была первая схема, использовавшая рандомизацию в процессе шифрования. Безопасность системы основана на сложности декодирования полных линейных кодов: для произвольного линейного кода задача декодирования не имеет эффективного решения.

Криптосистема имеет ряд преимуществ по сравнению с системой RSA. Шифрование и расшифрование выполняются быстрее, а с ростом длины ключа степень защиты данных растёт существенно быстрее. Система применима также в задачах аутентификации.

Идея системы состоит в выборе корректирующего кода, исправляющего определённое число ошибок, для которого существует эффективный алгоритм декодирования. С помощью секретного ключа такой код маскируется под произвольный линейный код, для которого задача декодирования не имеет эффективного решения.

Параметрами системы, общими для всех абонентов, являются длина кодовых слов n, размерность кода k, то есть число информационных битов в кодовом слове, и число исправляемых кодом ошибок t.

== Генерация ключа

Для получения открытого и соответствующего секретного ключа каждому из абонентов системы следует осуществить следующие действия:
+ Выбирается порождающая матрица G двоичного линейного кода длины n и размерности k, исправляющего t ошибок, для которого известен эффективный алгоритм декодирования.
+ Случайно выбирается двоичная невырожденная матрица S размерности k.
+ Случайно выбирается подстановочная матрица P размера n, задающая перестановку позиций кодовых слов.
+ Вычисляется матрица G1, равная произведению матрицы S, порождающей матрицы G и матрицы P.
+ Открытым ключом объявляется пара, состоящая из матрицы G1 и числа исправляемых ошибок t, а секретным ключом -- тройка, состоящая из матрицы S, порождающей матрицы G и матрицы P.

== Шифрование

Для того чтобы зашифровать сообщение M, предназначенное для абонента A, абоненту B следует выполнить следующие действия:
+ Сообщение M представляется в виде двоичного вектора длины k.
+ Выбирается случайный бинарный вектор ошибок Z длиной n, содержащий не более t единиц.
+ Вычисляется бинарный вектор C, равный произведению вектора сообщения на открытый ключ, сложенному с вектором ошибок Z, после чего результат направляется абоненту A.

== Расшифрование

Получив сообщение C, абонент A выполняет следующие действия:
+ Применяется обратная подстановка, позволяющая из вектора C получить вектор C1.
+ С помощью эффективного алгоритма декодирования кода с порождающей матрицей G из полученного вектора восстанавливается вектор M1.
+ Исходное сообщение M восстанавливается умножением вектора M1 на обратную матрицу к матрице S.

В качестве кода, исправляющего ошибки, в системе Мак-Элиса используется код Гоппы. Известно, что для любого неприводимого полинома степени t над двоичным полем существует бинарный код Гоппы длины n и размерности k не меньше разности n и произведения параметров m и t, исправляющий до t ошибок включительно, для которого имеется эффективный алгоритм декодирования.

Рекомендуемые параметры системы -- длина n, равная 1024, число исправляемых ошибок t, равное 38, и размерность k больше 644. Такие параметры приводят к тому, что открытый ключ имеет размер около 2^19 бит, а длина сообщения при шифровании увеличивается примерно в полтора раза, из-за чего система не получила широкого распространения.

= Ход работы

Реализация выполнена на языке программирования Go. Программа организована в виде набора пакетов: пакет asym определяет интерфейсы открытого и закрытого ключа, пакет mceliece содержит реализацию криптосистемы Мак-Элиса на основе кодов Гоппы, а пакеты config и app обеспечивают разбор аргументов командной строки и выполнение операций шифрования и расшифрования.

Интерфейс открытого ключа определяет метод шифрования, интерфейс закрытого ключа -- метод расшифрования. Каждый интерфейс принимает и возвращает байтовые последовательности.

Параметры системы заданы константами: параметр поля m равен 10, число исправляемых ошибок t равно 38, длина кодовых слов n равна 1024, а размерность кода k вычисляется как разность длины n и произведения параметров m и t и равна 644.

Открытый ключ представлен структурой, хранящей параметры системы и перемешанную порождающую матрицу G1. Закрытый ключ хранит ссылку на открытый, а также исходные секретные компоненты: матрицу S и обратную к ней, перестановку позиций и обратную к ней, неприводимый полином кода и таблицу вычетов, а также список информационных позиций кода.

Арифметика двоичного поля реализована с помощью предвычисленных таблиц экспонент и логарифмов. Умножение, деление, обращение и извлечение квадратного корня элементов поля выполняются табличными операциями. На их основе реализованы операции над многочленами: сложение, умножение, деление с остатком, нахождение наибольшего общего делителя, обращение, возведение в степень по модулю и вычисление значения многочлена в точке.

Генерация ключей выполняется следующей последовательностью действий. Случайным образом генерируется монический многочлен заданной степени, после чего проверяется его неприводимость; процесс повторяется, пока не будет получен неприводимый многочлен. Для каждой позиции кода вычисляется вычет, представляющий собой обратный к линейному многочлену по модулю неприводимого полинома, из которых строится проверочная матрица. Приведением проверочной матрицы к систематическому виду определяются свободные столбцы, образующие информационное множество, и строится порождающая матрица кода в систематической форме. Затем генерируется случайная невырожденная матрица S и находится обратная к ней, а также генерируется случайная перестановка позиций кодовых слов и обратная к ней. Выполняется перемешивание порождающей матрицы: столбцы переставляются согласно перестановке, а строки комбинируются с помощью матрицы S. Результатом является открытая порождающая матрица G1.

При шифровании входные данные дополняются служебным байтом и нулями до длины, кратной размеру информационного блока. Дополненные данные преобразуются в последовательность бит, которая разбивается на информационные векторы по k бит. Для каждого информационного вектора вычисляется произведение на открытую матрицу G1, после чего результат складывается со случайным вектором ошибок, содержащим ровно t единиц в случайно выбранных позициях. Полученное кодовое слово записывается в выходной файл; размер одного кодового слова составляет n бит.

При расшифровании каждый записанный блок преобразуется в вектор бит, к которому применяется обратная перестановка позиций. По установленным битам вектора вычисляется синдром как сумма вычетов соответствующих позиций. Из синдрома с помощью обращения многочленов и извлечения квадратного корня строится локатор ошибок, после чего выполняется его редукция и поиск корней, позволяющих определить позиции искажённых битов. Найденные ошибки исправляются, из восстановленного кодового слова извлекаются биты, соответствующие информационному множеству, и результат умножается на обратную матрицу к матрице S. Восстановленные данные освобождаются от дополнения, и при отсутствии служебного байта выводится сообщение об ошибке.

Ключи сохраняются и загружаются из текстовых файлов. Каждая строка файла содержит имя поля, знак равенства и значение в шестнадцатеричном представлении. Открытый ключ содержит параметры системы и перемешанную матрицу G1, закрытый ключ -- параметры системы, неприводимый полином, матрицу S и перестановку. При чтении ключа проверяется наличие всех обязательных полей, корректность размеров матриц и допустимость перестановки, а для закрытого ключа дополнительно проверяется невырожденность матрицы S. При загрузке закрытого ключа по полиному и матрице S восстанавливаются все производные компоненты: вычеты, проверочная и порождающая матрицы, обратные матрицы и информационное множество. Открытый ключ сохраняется с доступом на чтение для всех, закрытый -- только для владельца файла.

Работа программы управляется аргументами командной строки. Для асимметричного семейства задаётся используемый алгоритм, режим шифрования или расшифрования, пути к входному и выходному файлам. Возможны два способа указания ключей: генерация новой пары ключей с сохранением их в файлы либо загрузка готовых ключей. Для шифрования требуется открытый ключ, для расшифрования -- закрытый; неправильное использование ключей и повреждённые или неполные файлы отбрасываются с сообщением об ошибке.

Корректность реализации проверяется модульными тестами. Выполняется циклическое тестирование «шифрование -- расшифрование» на сообщениях различной длины, включая пустые, короткие и сообщения, длиннее одного блока, а также проверяется корректность работы с неверными и повреждёнными ключами и некорректные режимы использования.

#pagebreak()
#stp2024.heading_unnumbered[Заключение]

В ходе выполнения лабораторной работы была изучена криптосистема Мак-Элиса, построенная на основе кодов Гоппы: процедуры генерации ключей, шифрования и расшифрования, а также способы маскирования корректирующего кода под произвольный линейный код. На языке программирования Go было реализовано программное средство шифрования и расшифрования текстовых файлов.

Проведённое тестирование подтвердило корректность реализации: шифрование и последующее расшифрование восстанавливают исходные данные, а повреждённые ключи и некорректные входные данные корректно отбрасываются. Вектор случайных ошибок успешно исправляется алгоритмом декодирования во всех проверенных случаях.

Таким образом, поставленные цели и задачи были достигнуты. Реализация криптосистемы Мак-Элиса позволила получить практический опыт работы с асимметричной криптографией на основе теории кодирования и понять принципы построения систем с открытым ключом.

#stp2024.appendix(type:[обязательное], title:[Листинг программного кода])[

  // TODO: вставить листинг исходного кода программы
  #stp2024.listing[Исходный код программы][
    ```
    package mceliece

const (
	gfMod     = 0x409
	gfOrder   = 1023
	gfMask    = 0x3ff
	gfHighBit = 0x400
)

var (
	expT [2048]uint16
	logT [1024]uint16
)

func init() {
	v := uint16(1)
	for i := 0; i < gfOrder; i++ {
		expT[i] = v
		logT[v] = uint16(i)
		v <<= 1
		if v&gfHighBit != 0 {
			v ^= gfMod
		}
		v &= gfMask
	}
	for i := gfOrder; i < len(expT); i++ {
		expT[i] = expT[i-gfOrder]
	}
}

func gfMul(a, b uint16) uint16 {
	if a == 0 || b == 0 {
		return 0
	}
	return expT[int(logT[a])+int(logT[b])]
}

func gfDiv(a, b uint16) uint16 {
	if a == 0 {
		return 0
	}
	return expT[(int(logT[a])+gfOrder-int(logT[b]))%gfOrder]
}

func gfInv(a uint16) uint16 {
	return expT[(gfOrder-int(logT[a]))%gfOrder]
}

func gfSqrt(a uint16) uint16 {
	if a == 0 {
		return 0
	}
	return expT[(int(logT[a])*512)%gfOrder]
}

func pLen(p []uint16) int {
	n := len(p)
	for n > 0 && p[n-1] == 0 {
		n--
	}
	return n
}

func pIsZero(p []uint16) bool {
	return pLen(p) == 0
}

func pCopy(p []uint16) []uint16 {
	return append([]uint16(nil), p...)
}

func pAdd(a, b []uint16) []uint16 {
	n := len(a)
	if len(b) > n {
		n = len(b)
	}
	r := make([]uint16, 0, n)
	for i := 0; i < n; i++ {
		var x uint16
		if i < len(a) {
			x ^= a[i]
		}
		if i < len(b) {
			x ^= b[i]
		}
		r = append(r, x)
	}
	return r
}

func pMul(a, b []uint16) []uint16 {
	if pIsZero(a) || pIsZero(b) {
		return nil
	}
	da, db := pLen(a)-1, pLen(b)-1
	r := make([]uint16, da+db+1)
	for i := 0; i <= da; i++ {
		if a[i] == 0 {
			continue
		}
		for j := 0; j <= db; j++ {
			if b[j] == 0 {
				continue
			}
			r[i+j] ^= gfMul(a[i], b[j])
		}
	}
	return r
}

func pDivMod(a, b []uint16) ([]uint16, []uint16) {
	da, db := pLen(a), pLen(b)
	if db == 0 {
		return nil, pCopy(a)
	}
	lead := b[db-1]
	r := pCopy(a)
	rb := pLen(r)
	q := make([]uint16, 0, da)
	for i := 0; i < db-1; i++ {
		q = append(q, 0)
	}
	for rb >= db {
		shift := rb - db
		coeff := gfDiv(r[rb-1], lead)
		for shift >= len(q)-1 {
			q = append(q, 0)
		}
		q[shift] = coeff
		for j := 0; j < db; j++ {
			if b[j] == 0 {
				continue
			}
			r[shift+j] ^= gfMul(coeff, b[j])
		}
		rb = pLen(r)
	}
	return q, r
}

func pMod(a, b []uint16) []uint16 {
	_, r := pDivMod(a, b)
	return r
}

func pInv(a, g []uint16) []uint16 {
	r0, r1 := pCopy(g), pCopy(a)
	t0, t1 := []uint16{}, []uint16{1}
	for !pIsZero(r1) {
		q, rem := pDivMod(r0, r1)
		r0, r1 = r1, rem
		nq := pMul(q, t1)
		t0, t1 = t1, pAdd(t0, nq)
	}
	c := r0[0]
	if c != 1 {
		ci := gfInv(c)
		for i := range t0 {
			t0[i] = gfMul(t0[i], ci)
		}
	}
	return t0
}

func pEval(p []uint16, x uint16) uint16 {
	r := uint16(0)
	for i := len(p) - 1; i >= 0; i-- {
		r = gfMul(r, x)
		r ^= p[i]
	}
	return r
}

func pPowMod(a, g []uint16, squarings int) []uint16 {
	r := pCopy(a)
	for i := 0; i < squarings; i++ {
		r = pMod(pMul(r, r), g)
	}
	return r
}

func pSqrtMod(a, g []uint16, fieldDegree int) []uint16 {
	r := pCopy(a)
	for i := 0; i < fieldDegree-1; i++ {
		r = pMod(pMul(r, r), g)
	}
	return r
}

func pGcd(a, b []uint16) []uint16 {
	a, b = pCopy(a), pCopy(b)
	for !pIsZero(b) {
		_, r := pDivMod(a, b)
		a, b = b, r
	}
	return a
}

package mceliece

import (
	"crypto/rand"
	"fmt"
	"math/bits"
)

func pEquals(a, b []uint16) bool {
	a, b = a[:pLen(a)], b[:pLen(b)]
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

func randFieldElem() (uint16, error) {
	var b [2]byte
	if _, err := rand.Read(b[:]); err != nil {
		return 0, err
	}
	return uint16(b[0]) | uint16(b[1])<<8&gfMask, nil
}

func randMonicPoly(deg int) ([]uint16, error) {
	p := make([]uint16, deg+1)
	p[deg] = 1
	for i := 0; i < deg; i++ {
		v, err := randFieldElem()
		if err != nil {
			return nil, err
		}
		if v == 0 {
			v = 1
		}
		p[i] = v
	}
	return p, nil
}

func randomIrreducible(deg, m int) ([]uint16, error) {
	for {
		g, err := randMonicPoly(deg)
		if err != nil {
			return nil, err
		}
		if isIrreducible(g, m) {
			return g, nil
		}
	}
}

func isIrreducible(g []uint16, m int) bool {
	deg := pLen(g) - 1
	if deg < 1 {
		return false
	}
	mt := m * deg
	x := []uint16{0, 1}
	if !pEquals(pPowMod(x, g, mt), x) {
		return false
	}
	distinct := make(map[int]bool)
	n := deg
	for d := 2; d*d <= n; d++ {
		for n%d == 0 {
			distinct[d] = true
			n /= d
		}
	}
	if n > 1 {
		distinct[n] = true
	}
	for d := range distinct {
		v := pPowMod(x, g, mt/d)
		dv := pAdd(v, x)
		if pLen(pGcd(dv, g)) != 1 {
			return false
		}
	}
	return true
}

func buildResidues(g []uint16, n int) ([][]uint16, error) {
	res := make([][]uint16, n)
	for a := 0; a < n; a++ {
		lin := []uint16{uint16(a), 1}
		res[a] = pInv(lin, g)
	}
	return res, nil
}

func parityRows(res [][]uint16, m int) [][]uint64 {
	rows := len(res[0]) * m
	words := (len(res) + 63) / 64
	h := make([][]uint64, rows)
	for j := 0; j < len(res[0]); j++ {
		for b := 0; b < m; b++ {
			row := make([]uint64, words)
			for i := 0; i < len(res); i++ {
				if res[i][j]>>uint(b)&1 != 0 {
					row[i/64] |= 1 << uint(i%64)
				}
			}
			h[j*m+b] = row
		}
	}
	return h
}

func rref(rows [][]uint64, cols int) ([]int, []int) {
	pivCols, pivRows := []int{}, []int{}
	pr := 0
	for col := 0; col < cols && pr < len(rows); col++ {
		pivot := -1
		for i := pr; i < len(rows); i++ {
			if rows[i][col/64]&(1<<uint(col%64)) != 0 {
				pivot = i
				break
			}
		}
		if pivot == -1 {
			continue
		}
		rows[pr], rows[pivot] = rows[pivot], rows[pr]
		for i := 0; i < len(rows); i++ {
			if i != pr && rows[i][col/64]&(1<<uint(col%64)) != 0 {
				for w := 0; w < len(rows[i]); w++ {
					rows[i][w] ^= rows[pr][w]
				}
			}
		}
		pivCols = append(pivCols, col)
		pivRows = append(pivRows, pr)
		pr++
	}
	return pivCols, pivRows
}

func systematicGenerator(h [][]uint64, cols, k int) ([][]uint64, []int, error) {
	work := make([][]uint64, len(h))
	for i := range h {
		work[i] = append([]uint64(nil), h[i]...)
	}
	pivCols, pivRows := rref(work, cols)

	free := make([]int, 0, cols-len(pivCols))
	pivSet := make(map[int]bool, len(pivCols))
	for _, c := range pivCols {
		pivSet[c] = true
	}
	for c := 0; c < cols; c++ {
		if !pivSet[c] {
			free = append(free, c)
		}
	}
	if len(free) < k {
		return nil, nil, fmt.Errorf("mceliece: code dimension %d is smaller than %d", len(free), k)
	}
	info := free[:k]

	words := (cols + 63) / 64
	g := make([][]uint64, k)
	for i, ci := range info {
		row := make([]uint64, words)
		row[ci/64] |= 1 << uint(ci%64)
		for j, p := range pivCols {
			if work[pivRows[j]][ci/64]&(1<<uint(ci%64)) != 0 {
				row[p/64] |= 1 << uint(p%64)
			}
		}
		g[i] = row
	}
	return g, info, nil
}

func popCountRow(row []uint64) int {
	n := 0
	for _, w := range row {
		n += bits.OnesCount64(w)
	}
	return n
}

package mceliece

type decoder struct {
	m   int
	t   int
	mt  int
	n   int
	g   []uint16
	res [][]uint16
}

func (d *decoder) syndrome(w []bool) []uint16 {
	s := []uint16{}
	for i := 0; i < d.n; i++ {
		if w[i] {
			s = pAdd(s, d.res[i])
		}
	}
	return s
}

func (d *decoder) decodeErrors(w []bool) ([]bool, error) {
	sx := d.syndrome(w)
	if pIsZero(sx) {
		return make([]bool, d.n), nil
	}

	t0 := pInv(sx, d.g)
	u := pSqrtMod(pAdd(t0, []uint16{0, 1}), d.g, d.mt)

	var a, b []uint16
	if pIsZero(u) {
		a = []uint16{}
		b = []uint16{1}
	} else {
		a, b = d.reduceLattice(u)
	}

	eps := pAdd(pMul(a, a), shiftB(pMul(b, b)))
	e := make([]bool, d.n)
	for i := 0; i < d.n; i++ {
		if pEval(eps, uint16(i)) == 0 {
			e[i] = true
		}
	}
	return e, nil
}

func shiftB(p []uint16) []uint16 {
	r := append([]uint16{0}, p...)
	return r
}

func (d *decoder) reduceLattice(u []uint16) ([]uint16, []uint16) {
	bestScore := d.t*2 + 1
	var bestA, bestB []uint16

	rPrev := pCopy(d.g)
	rCur := pCopy(u)
	yPrev := []uint16{}
	yCur := []uint16{1}

	for {
		da, db := pLen(rCur)-1, pLen(yCur)-1
		score := 0
		if da >= 0 {
			score = 2 * da
		}
		if db >= 0 {
			if 2*db+1 > score {
				score = 2*db + 1
			}
		}
		if score < bestScore {
			bestScore = score
			bestA = pCopy(rCur)
			bestB = pCopy(yCur)
		}

		if pLen(rCur) <= 1 {
			break
		}
		q, rem := pDivMod(rPrev, rCur)
		rPrev, rCur = rCur, rem
		nq := pMul(q, yCur)
		yPrev, yCur = yCur, pAdd(yPrev, nq)
	}
	return bestA, bestB
}

func (d *decoder) decode(w []bool) ([]bool, error) {
	e, err := d.decodeErrors(w)
	if err != nil {
		return nil, err
	}
	out := make([]bool, d.n)
	for i := 0; i < d.n; i++ {
		out[i] = w[i] != e[i]
	}
	return out, nil
}

package mceliece

import (
	"crypto/rand"
	"encoding/binary"
	"errors"
)

const (
	mcM          = 10
	mcT          = 38
	mcN          = 1 << mcM
	mcK          = mcN - mcM*mcT
	mcCodeWords  = (mcN + 63) / 64
	mcBlockBytes = mcN / 8
	mcUnitBytes  = mcK / 4
)

type PublicKey struct {
	M, N, T, K int
	G1         [][]uint64
}

type PrivateKey struct {
	Public *PublicKey
	S      [][]uint64
	P      []uint32
	g      []uint16
	info   []int
	SInv   [][]uint64
	PInv   []uint32
	res    [][]uint16
}

func GenerateKey() (*PrivateKey, error) {
	m, t, n, k := mcM, mcT, mcN, mcK

	g, err := randomIrreducible(t, m)
	if err != nil {
		return nil, err
	}
	res, err := buildResidues(g, n)
	if err != nil {
		return nil, err
	}
	h := parityRows(res, m)
	gen, info, err := systematicGenerator(h, n, k)
	if err != nil {
		return nil, err
	}

	var s, sInv [][]uint64
	for {
		s, err = randBitsMat(k)
		if err != nil {
			return nil, err
		}
		sInv, err = invertBitsMat(s, k)
		if err == nil {
			break
		}
	}
	p := randPermutation(n)
	g1, err := scramble(gen, s, p, n)
	if err != nil {
		return nil, err
	}

	return &PrivateKey{
		Public: &PublicKey{M: m, N: n, T: t, K: k, G1: g1},
		S:      s,
		P:      p,
		g:      g,
		info:   info,
		SInv:   sInv,
		PInv:   inversePermutation(p),
		res:    res,
	}, nil
}

func scramble(g, s [][]uint64, p []uint32, n int) ([][]uint64, error) {
	words := (n + 63) / 64
	gp := make([][]uint64, len(g))
	for r := 0; r < len(g); r++ {
		row := make([]uint64, words)
		for i := 0; i < n; i++ {
			if g[r][i/64]&(1<<uint(i%64)) != 0 {
				row[p[i]/64] |= 1 << uint(p[i]%64)
			}
		}
		gp[r] = row
	}
	g1 := make([][]uint64, len(g))
	for r := 0; r < len(g); r++ {
		row := make([]uint64, words)
		for j := 0; j < len(s[r])*64 && j < len(gp); j++ {
			if s[r][j/64]&(1<<uint(j%64)) != 0 {
				for w := 0; w < words; w++ {
					row[w] ^= gp[j][w]
				}
			}
		}
		g1[r] = row
	}
	return g1, nil
}

func randBitsMat(rows int) ([][]uint64, error) {
	words := (rows + 63) / 64
	mat := make([][]uint64, rows)
	for r := 0; r < rows; r++ {
		row := make([]uint64, words)
		buf := make([]byte, words*8)
		if _, err := rand.Read(buf); err != nil {
			return nil, err
		}
		for w := 0; w < words; w++ {
			row[w] = binary.LittleEndian.Uint64(buf[w*8:])
		}
		if w := rows % 64; w != 0 {
			row[words-1] &= (1 << uint(w)) - 1
		}
		mat[r] = row
	}
	return mat, nil
}

func invertBitsMat(mat [][]uint64, size int) ([][]uint64, error) {
	words := (size + 63) / 64
	a := make([][]uint64, size)
	id := make([][]uint64, size)
	for r := 0; r < size; r++ {
		a[r] = append([]uint64(nil), mat[r]...)
		id[r] = make([]uint64, words)
		id[r][r/64] = 1 << uint(r%64)
	}
	for col := 0; col < size; col++ {
		pivot := -1
		for r := col; r < size; r++ {
			if a[r][col/64]&(1<<uint(col%64)) != 0 {
				pivot = r
				break
			}
		}
		if pivot == -1 {
			return nil, errors.New("mceliece: matrix is singular")
		}
		a[col], a[pivot] = a[pivot], a[col]
		id[col], id[pivot] = id[pivot], id[col]
		for r := 0; r < size; r++ {
			if r != col && a[r][col/64]&(1<<uint(col%64)) != 0 {
				for w := 0; w < words; w++ {
					a[r][w] ^= a[col][w]
					id[r][w] ^= id[col][w]
				}
			}
		}
	}
	return id, nil
}

func randPermutation(n int) []uint32 {
	p := make([]uint32, n)
	for i := range p {
		p[i] = uint32(i)
	}
	for i := n - 1; i > 0; i-- {
		j := randUint32(int(i + 1))
		p[i], p[j] = p[j], p[i]
	}
	return p
}

func inversePermutation(p []uint32) []uint32 {
	inv := make([]uint32, len(p))
	for i, v := range p {
		inv[v] = uint32(i)
	}
	return inv
}

func randUint32(n int) int {
	var b [4]byte
	if _, err := rand.Read(b[:]); err != nil {
		return 0
	}
	return int(binary.LittleEndian.Uint32(b[:]) % uint32(n))
}

func xorRows(mat [][]uint64, mask []uint64, out []uint64) {
	for i := 0; i < len(mat); i++ {
		if mask[i/64]&(1<<uint(i%64)) != 0 {
			for w := range out {
				out[w] ^= mat[i][w]
			}
		}
	}
}

func randomErrorVector(t, n int) ([]uint64, error) {
	e := make([]uint64, (n+63)/64)
	chosen := make([]int, 0, t)
	inSet := make([]bool, n)
	for len(chosen) < t {
		j := randUint32(n)
		if !inSet[j] {
			inSet[j] = true
			chosen = append(chosen, j)
		}
	}
	for _, j := range chosen {
		e[j/64] |= 1 << uint(j%64)
	}
	return e, nil
}

func (pub *PublicKey) Encrypt(plaintext []byte) ([]byte, error) {
	if pub == nil || pub.G1 == nil {
		return nil, errors.New("mceliece: invalid public key")
	}
	if len(pub.G1) != pub.K {
		return nil, errors.New("mceliece: invalid public key")
	}

	padded := append([]byte(nil), plaintext...)
	padded = append(padded, 0x80)
	for len(padded)%mcUnitBytes != 0 {
		padded = append(padded, 0)
	}

	bits := bitsFromBytes(padded)
	blocks := len(bits) / pub.K
	out := make([]byte, 0, blocks*mcBlockBytes)

	for b := 0; b < blocks; b++ {
		mask := make([]uint64, (pub.K+63)/64)
		for i := 0; i < pub.K; i++ {
			if bits[b*pub.K+i] {
				mask[i/64] |= 1 << uint(i%64)
			}
		}
		c := make([]uint64, mcCodeWords)
		xorRows(pub.G1, mask, c)
		e, err := randomErrorVector(pub.T, pub.N)
		if err != nil {
			return nil, err
		}
		for w := range c {
			c[w] ^= e[w]
		}
		out = append(out, wordsToBytes(c)...)
	}
	return out, nil
}

func (k *PrivateKey) Decrypt(ciphertext []byte) ([]byte, error) {
	if k == nil || k.Public == nil || k.SInv == nil || k.g == nil {
		return nil, errors.New("mceliece: invalid private key")
	}
	if len(ciphertext) == 0 {
		return nil, nil
	}
	if len(ciphertext)%mcBlockBytes != 0 {
		return nil, errors.New("mceliece: ciphertext length is not a multiple of block size")
	}

	dec := &decoder{m: k.Public.M, t: k.Public.T, mt: k.Public.M * k.Public.T, n: k.Public.N, g: k.g, res: k.res}

	blocks := len(ciphertext) / mcBlockBytes
	messageBits := make([]bool, 0, blocks*k.Public.K)
	wordsK := (k.Public.K + 63) / 64

	for b := 0; b < blocks; b++ {
		block := ciphertext[b*mcBlockBytes : (b+1)*mcBlockBytes]
		c := bytesToWords(block)
		c1 := make([]uint64, mcCodeWords)
		for j := 0; j < k.Public.N; j++ {
			if c[k.P[j]/64]&(1<<uint(k.P[j]%64)) != 0 {
				c1[j/64] |= 1 << uint(j%64)
			}
		}
		w := wordsToBits(c1, k.Public.N)
		corrected, err := dec.decode(w)
		if err != nil {
			return nil, err
		}
		m1 := make([]uint64, wordsK)
		for idx, pos := range k.info {
			if corrected[pos] {
				m1[idx/64] |= 1 << uint(idx%64)
			}
		}
		m := make([]uint64, wordsK)
		xorRows(k.SInv, m1, m)
		for i := 0; i < k.Public.K; i++ {
			messageBits = append(messageBits, m[i/64]&(1<<uint(i%64)) != 0)
		}
	}

	full := bytesFromBits(messageBits)
	for len(full) > 0 && full[len(full)-1] == 0 {
		full = full[:len(full)-1]
	}
	if len(full) == 0 || full[len(full)-1] != 0x80 {
		return nil, errors.New("mceliece: decryption failed (padding not found)")
	}
	return full[:len(full)-1], nil
}

func bitsFromBytes(b []byte) []bool {
	bits := make([]bool, len(b)*8)
	for i, v := range b {
		for j := 0; j < 8; j++ {
			bits[i*8+j] = v&(1<<uint(7-j)) != 0
		}
	}
	return bits
}

func bytesFromBits(bits []bool) []byte {
	out := make([]byte, (len(bits)+7)/8)
	for i, v := range bits {
		if v {
			out[i/8] |= 1 << uint(7-i%8)
		}
	}
	return out
}

func bytesToWords(b []byte) []uint64 {
	words := (len(b)*8 + 63) / 64
	out := make([]uint64, words)
	for i := 0; i < len(b)*8; i++ {
		if i < len(b)*8 && b[i/8]&(1<<uint(7-i%8)) != 0 {
			out[i/64] |= 1 << uint(i%64)
		}
	}
	return out
}

func wordsToBytes(w []uint64) []byte {
	n := len(w) * 64
	out := make([]byte, n/8)
	for i := 0; i < n; i++ {
		if w[i/64]&(1<<uint(i%64)) != 0 {
			out[i/8] |= 1 << uint(7-i%8)
		}
	}
	return out
}

func wordsToBits(w []uint64, n int) []bool {
	bits := make([]bool, n)
	for i := 0; i < n; i++ {
		bits[i] = w[i/64]&(1<<uint(i%64)) != 0
	}
	return bits
}

package mceliece

import (
	"encoding/binary"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"strconv"
	"strings"
)

const (
	privKeyFileMode = 0600
	pubKeyFileMode  = 0644
)

func (k *PublicKey) Save(path string) error {
	if k == nil || k.G1 == nil {
		return errors.New("mceliece: cannot save an empty public key")
	}
	var b strings.Builder
	fmt.Fprintf(&b, "m=%d\nn=%d\nt=%d\nk=%d\ng1=%s\n", k.M, k.N, k.T, k.K, hex.EncodeToString(matToBytes(k.G1)))
	return os.WriteFile(path, []byte(b.String()), pubKeyFileMode)
}

func (k *PrivateKey) Save(path string) error {
	if k == nil || k.S == nil || k.P == nil || k.g == nil {
		return errors.New("mceliece: cannot save an empty private key")
	}
	var b strings.Builder
	fmt.Fprintf(&b, "m=%d\nn=%d\nt=%d\nk=%d\n", k.Public.M, k.Public.N, k.Public.T, k.Public.K)
	fmt.Fprintf(&b, "g=%s\ns=%s\np=%s\n", hex.EncodeToString(polyToBytes(k.g)), hex.EncodeToString(matToBytes(k.S)), hex.EncodeToString(permsToBytes(k.P)))
	return os.WriteFile(path, []byte(b.String()), privKeyFileMode)
}

func LoadPublicKey(path string) (*PublicKey, error) {
	values, err := readFields(path, []string{"m", "n", "t", "k", "g1"})
	if err != nil {
		return nil, err
	}
	var m, n, t, k int
	if err := parseHead(values, &m, &n, &t, &k); err != nil {
		return nil, fmt.Errorf("mceliece: %s: %w", path, err)
	}
	raw, err := hex.DecodeString(values["g1"])
	if err != nil {
		return nil, fmt.Errorf("mceliece: %s: invalid g1 hex: %w", path, err)
	}
	words := (n + 63) / 64
	if len(raw) != k*words*8 {
		return nil, fmt.Errorf("mceliece: %s: g1 has wrong size", path)
	}
	return &PublicKey{M: m, N: n, T: t, K: k, G1: matFromBytes(raw, k, words)}, nil
}

func LoadPrivateKey(path string) (*PrivateKey, error) {
	values, err := readFields(path, []string{"m", "n", "t", "k", "g", "s", "p"})
	if err != nil {
		return nil, err
	}
	var m, n, t, k int
	if err := parseHead(values, &m, &n, &t, &k); err != nil {
		return nil, fmt.Errorf("mceliece: %s: %w", path, err)
	}

	g, err := polyFromBytes(values["g"])
	if err != nil || pLen(g)-1 != t {
		return nil, fmt.Errorf("mceliece: %s: invalid goppa polynomial", path)
	}

	wordsK := (k + 63) / 64
	sRaw, err := hex.DecodeString(values["s"])
	if err != nil {
		return nil, fmt.Errorf("mceliece: %s: invalid s hex: %w", path, err)
	}
	if len(sRaw) != k*wordsK*8 {
		return nil, fmt.Errorf("mceliece: %s: s has wrong size", path)
	}
	s := matFromBytes(sRaw, k, wordsK)

	p, err := permsFromBytes(values["p"])
	if err != nil {
		return nil, fmt.Errorf("mceliece: %s: invalid permutation: %w", path, err)
	}
	if len(p) != n {
		return nil, fmt.Errorf("mceliece: %s: permutation has wrong size", path)
	}

	sInv, err := invertBitsMat(s, k)
	if err != nil {
		return nil, fmt.Errorf("mceliece: %s: singular scrambler s: %w", path, err)
	}

	res, err := buildResidues(g, n)
	if err != nil {
		return nil, err
	}
	h := parityRows(res, m)
	gen, info, err := systematicGenerator(h, n, k)
	if err != nil {
		return nil, err
	}
	g1, err := scramble(gen, s, p, n)
	if err != nil {
		return nil, err
	}

	return &PrivateKey{
		Public: &PublicKey{M: m, N: n, T: t, K: k, G1: g1},
		S:      s,
		P:      p,
		g:      g,
		info:   info,
		SInv:   sInv,
		PInv:   inversePermutation(p),
		res:    res,
	}, nil
}

func parseHead(values map[string]string, m, n, t, k *int) error {
	var err error
	if *m, err = strconv.Atoi(values["m"]); err != nil || *m <= 0 {
		return errors.New("invalid parameter m")
	}
	if *n, err = strconv.Atoi(values["n"]); err != nil || *n <= 0 {
		return errors.New("invalid parameter n")
	}
	if *t, err = strconv.Atoi(values["t"]); err != nil || *t <= 0 {
		return errors.New("invalid parameter t")
	}
	if *k, err = strconv.Atoi(values["k"]); err != nil || *k <= 0 {
		return errors.New("invalid parameter k")
	}
	return nil
}

func readFields(path string, required []string) (map[string]string, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	values := make(map[string]string)
	for _, line := range strings.Split(string(data), "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		name, value, ok := strings.Cut(line, "=")
		if !ok {
			continue
		}
		values[name] = strings.TrimSpace(value)
	}
	for _, name := range required {
		if _, ok := values[name]; !ok {
			return nil, fmt.Errorf("mceliece: %s: missing field %s", path, name)
		}
	}
	return values, nil
}

func matToBytes(mat [][]uint64) []byte {
	words := len(mat[0])
	out := make([]byte, 0, len(mat)*words*8)
	buf := make([]byte, 8)
	for r := range mat {
		for w := 0; w < words; w++ {
			binary.LittleEndian.PutUint64(buf, mat[r][w])
			out = append(out, buf...)
		}
	}
	return out
}

func matFromBytes(b []byte, rows, words int) [][]uint64 {
	mat := make([][]uint64, rows)
	for r := 0; r < rows; r++ {
		row := make([]uint64, words)
		for w := 0; w < words; w++ {
			row[w] = binary.LittleEndian.Uint64(b[(r*words+w)*8:])
		}
		mat[r] = row
	}
	return mat
}

func polyToBytes(p []uint16) []byte {
	out := make([]byte, 0, len(p)*2)
	buf := make([]byte, 2)
	for _, v := range p {
		binary.LittleEndian.PutUint16(buf, v)
		out = append(out, buf...)
	}
	return out
}

func polyFromBytes(hexStr string) ([]uint16, error) {
	b, err := hex.DecodeString(hexStr)
	if err != nil || len(b)%2 != 0 {
		return nil, err
	}
	p := make([]uint16, len(b)/2)
	for i := 0; i < len(p); i++ {
		p[i] = binary.LittleEndian.Uint16(b[i*2:])
	}
	return p, nil
}

func permsToBytes(p []uint32) []byte {
	out := make([]byte, 0, len(p)*2)
	buf := make([]byte, 2)
	for _, v := range p {
		binary.LittleEndian.PutUint16(buf, uint16(v))
		out = append(out, buf...)
	}
	return out
}

func permsFromBytes(hexStr string) ([]uint32, error) {
	b, err := hex.DecodeString(hexStr)
	if err != nil || len(b)%2 != 0 {
		return nil, err
	}
	p := make([]uint32, len(b)/2)
	seen := make(map[uint32]bool, len(p))
	for i := 0; i < len(p); i++ {
		v := uint32(binary.LittleEndian.Uint16(b[i*2:]))
		if seen[v] {
			return nil, errors.New("duplicate element")
		}
		seen[v] = true
		p[i] = v
	}
	return p, nil
}

    ```
  ]
]