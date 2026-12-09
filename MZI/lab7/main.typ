#import "lib/stp2024.typ"
#show: stp2024.template

#include "Title.typ"

#counter(page).update(2)

#stp2024.full_outline()

= Постановка задачи

Целью лабораторной работы является изучение асимметричной криптографии на эллиптических кривых и практическая реализация схемы шифрования и расшифрования, являющейся аналогом алгоритма Эль-Гамаля на основе эллиптических кривых.

В рамках работы требуется:
- изучить теоретические основы эллиптических кривых над конечным полем;
- реализовать арифметику точек эллиптической кривой, включая сложение, удвоение и скалярное умножение;
- реализовать генерацию открытого и закрытого ключей;
- реализовать кодирование блоков сообщения в точки кривой и обратное декодирование;
- реализовать программное средство шифрования и расшифрования текстовых и бинарных файлов;
- протестировать корректность реализации и обработку ошибочных ситуаций.

= Краткие теоретические сведения

== Общие сведения об эллиптических кривых

Эллиптической кривой над простым конечным полем называется множество точек, удовлетворяющих уравнению

$ y^2 = x^3 + a x + b mod p $

где p -- простое число, а коэффициенты a и b задают форму кривой. Вместе с точкой на бесконечности множество точек образует абелеву группу. Стойкость криптосистем на эллиптических кривых основывается на сложности задачи дискретного логарифмирования: по известным точкам P и Q = dP вычислительно сложно определить скаляр d.

В работе используется 256-битная тестовая кривая из RFC 7091. Для неё заданы простые числа p и q, коэффициенты a и b и порождающая точка P. Порядок точки P равен q, а кофактор равен единице, поэтому все точки подгруппы, кроме точки на бесконечности, имеют порядок q.

== Сложение и удвоение точек

Сложение двух различных точек P и Q выполняется по формулам

$ lambda = (y_Q - y_P) (x_Q - x_P)^{-1} mod p $

$ x_R = lambda^2 - x_P - x_Q mod p $

$ y_R = lambda (x_P - x_R) - y_P mod p $

Если точки совпадают, применяется удвоение:

$ lambda = (3 x_P^2 + a) (2 y_P)^{-1} mod p $

Результат сложения точки с её обратной точкой, а также удвоение точки с нулевой координатой y дают точку на бесконечности. Все операции выполняются по модулю p, а обратный элемент находится с помощью расширенного алгоритма Евклида, реализованного в стандартной библиотеке больших чисел.

== Скалярное умножение

Скалярное умножение kP вычисляется двоичным методом. Результат инициализируется точкой на бесконечности. Затем скаляр просматривается по битам, начиная с младшего: если текущий бит установлен, к результату прибавляется текущее слагаемое, после чего слагаемое удваивается. Число операций пропорционально длине скаляра, что позволяет эффективно вычислять открытые ключи, эфемерные ключи и общие секреты.

== Схема Эль-Гамаля на эллиптических кривых

Закрытым ключом является случайный скаляр d из диапазона от 1 до q - 1. Открытый ключ вычисляется как точка Q = dP. Для шифрования сообщения, представленного точкой M, отправитель выбирает случайный скаляр k и вычисляет пару точек

$ C_1 = k P $

$ C_2 = M + k Q $

Получатель, зная закрытый ключ d, восстанавливает сообщение по формуле

$ M = C_2 - d C_1 $

поскольку dC1 = dkP = kQ. Случайное значение k делает шифрование вероятностным: два шифрования одного и того же сообщения дают разные шифртексты. Стойкость схемы основывается на сложности задачи дискретного логарифмирования на эллиптической кривой.

== Кодирование Коблица

Сообщение представляет собой последовательность байт, которую необходимо отобразить в точку кривой. Для этого используется кодирование Коблица. Блок сообщения интерпретируется как целое число m, после чего ищется такое значение j из диапазона от 0 до K - 1, при котором точка с координатой

$ x = m K + j $

лежит на кривой. В реализации K равно 100. Для найденной координаты x вычисляется правая часть уравнения кривой и из неё извлекается квадратный корень по модулю p. При декодировании исходное число восстанавливается как m = x div K. Поскольку K существенно меньше p, такое кодирование не меняет порядок величины блока и позволяет однозначно восстановить сообщение.

== Формат шифртекста

Перед шифрованием к сообщению добавляется четырёхбайтовый заголовок с длиной исходных данных в формате big-endian. Полученная последовательность дополняется нулями до длины, кратной 31 байту. Каждый блок из 31 байта кодируется точкой кривой и шифруется независимо. Одна пара точек C1 и C2 записывается в виде 128-байтового блока: по 32 байта на каждую координату C1x, C1y, C2x и C2y. Размер шифртекста для файла длиной N байт равен числу блоков, округлённому вверх до целого, умноженному на 128 байт: каждый блок содержит четыре координаты по 32 байта. Пустой файл также даёт один блок, поскольку заголовок длины всегда присутствует.

= Ход работы

== Структура программного средства

Реализация выполнена на языке программирования Go. Пакет elgamal содержит параметры кривой, арифметику точек, кодирование Коблица, генерацию ключей, шифрование, расшифрование и работу с ключевыми файлами. Пакет asym определяет общие интерфейсы открытого и закрытого ключа. Пакеты config и app обеспечивают разбор аргументов командной строки и выполнение операции.

Интерфейс открытого ключа содержит метод Encrypt, интерфейс закрытого ключа -- метод Decrypt. Оба метода принимают и возвращают последовательности байт, что позволяет использовать реализацию Эль-Гамаля наряду с другими асимметричными алгоритмами без изменения прикладного кода.

== Арифметика кривой

Точка представлена структурой с координатами x и y и признаком точки на бесконечности. Функция сложения обрабатывает случаи точки на бесконечности, совпадения точек и сложения взаимно обратных точек. Для вычисления обратного элемента по модулю p используется функция ModInverse из пакета math/big. Удвоение точки реализовано отдельной функцией и также учитывает точку на бесконечности и нулевую координату y.

Скалярное умножение реализовано двоичным методом с последовательным удвоением. Проверка принадлежности точки кривой подставляет координаты в уравнение и сравнивает левую и правую части по модулю p. Дополнительно проверяется, что координаты находятся в диапазоне от 0 до p - 1.

Для кодирования сообщения вычисляется правая часть уравнения кривой в точке x. Если она является квадратичным вычетом, из неё извлекается квадратный корень. Используется алгоритм Тонелли -- Шенкса, реализованный в функции sqrtModP. Символ Лежандра определяется возведением в степень (p - 1) / 2 по модулю p. Если корень найти не удалось, значение j увеличивается, и проверка повторяется.

== Кодирование и декодирование блоков

Функция encodeMessage перебирает значения j от 0 до 99 и для каждого вычисляет x = 100 m + j. Если точка с такой координатой лежит на кривой, она возвращается как представление блока. Если ни одно значение j не подошло, возвращается ошибка. При расшифровании координата x восстановленной точки делится на 100, а результат проверяется на допустимый размер блока. Полученное число записывается в 31-байтовое поле.

== Генерация ключей

Закрытый ключ генерируется с помощью crypto/rand как случайное число из диапазона от 1 до q - 1. Открытый ключ вычисляется скалярным умножением dP. Сгенерированная пара сохраняется в текстовые файлы: закрытый ключ записывается по указанному пути, открытый -- в файл с суффиксом .pub. Закрытый ключ содержит поля curve, d, x и y, открытый -- поля curve, x и y.

== Шифрование

При шифровании вычисляется длина дополненной последовательности: к длине сообщения прибавляется четыре байта заголовка, после чего результат округляется вверх до кратности 31. В начало последовательности записывается длина исходного сообщения, затем копируются данные. Каждый 31-байтовый блок преобразуется в точку кривой, для него генерируется случайный эфемерный скаляр k, вычисляются точки C1 = kP и C2 = M + kQ. Координаты точек записываются в выходной блок по 32 байта в формате big-endian.

== Расшифрование

При расшифровании длина входных данных проверяется на кратность 128 байтам. Каждый блок разбирается на четыре координаты, после чего проверяется, что точки C1 и C2 лежат на кривой. Вычисляется общая точка dC1, затем сообщение восстанавливается как C2 - dC1. Если результатом является точка на бесконечности, возвращается ошибка. Из координаты x восстанавливается числовое значение блока, которое записывается в 31-байтовое поле. После обработки всех блоков из заголовка извлекается длина исходных данных, проверяется соответствие количества блоков этой длине и возвращается исходное сообщение без дополнения.

== Хранение ключей

Ключи хранятся в текстовом формате, по одной паре «имя поля = значение» на строку. При загрузке проверяется наличие всех обязательных полей, корректность шестнадцатеричных чисел и поддержка имени кривой. Для открытого ключа проверяется принадлежность точки кривой. Для закрытого ключа дополнительно проверяется диапазон скаляра и равенство Q = dP, что позволяет обнаружить повреждённую или несоответствующую пару ключей. Закрытый ключ сохраняется с правами 600, открытый -- с правами 644.

== Интерфейс командной строки

Семейство алгоритмов задаётся флагом family со значением asym, алгоритм -- флагом algorithm со значением elgamal. Режим работы выбирается флагом mode: encrypt или decrypt. Пути к входному и выходному файлам задаются флагами in и out. Для шифрования используется открытый ключ pubKey или генерация новой пары genKey, для расшифрования -- закрытый ключ privKey.

Программа проверяет, что указан ровно один источник ключа, что открытый ключ не используется для расшифрования, а закрытый -- для шифрования. При генерации пары выводятся пути к созданным файлам. При успешной операции сообщение об ошибке не выводится, а результат записывается в выходной файл.

#pagebreak()
#stp2024.heading_unnumbered[Заключение]

В ходе выполнения лабораторной работы были изучены принципы построения криптосистем на эллиптических кривых и схема Эль-Гамаля. На языке программирования Go была реализована арифметика точек эллиптической кривой, генерация ключевых пар, кодирование Коблица, шифрование и расшифрование файлов, а также хранение ключей и интерфейс командной строки.

Проведённое тестирование подтвердило корректность реализации. Шифрование и последующее расшифрование восстанавливают исходные данные для пустых, коротких и многоблочных сообщений. Два шифрования одного и того же сообщения дают разные результаты благодаря случайному эфемерному ключу. Повреждённые шифртексты, чужие ключи и некорректные ключевые файлы корректно отвергаются.

Таким образом, поставленные цели и задачи были достигнуты. Реализация аналога Эль-Гамаля на эллиптических кривых позволила получить практический опыт работы с асимметричной криптографией и понять, как свойства группы точек кривой обеспечивают стойкость схемы шифрования.

#stp2024.appendix(type:[обязательное], title:[Листинг программного кода])[

#set par(justify: false)
#show raw.where(block: true): it => {
  for line in it.text.split("\n") {
    if line == "" { linebreak() } else { text(size: 9pt, raw(line, block: false)); linebreak() }
  }
}

  #stp2024.listing[Параметры кривой, арифметика, кодирование и операции шифрования][
```
package elgamal

import (
	"crypto/rand"
	"encoding/binary"
	"errors"
	"fmt"
	"math/big"
)

const (
	curveName  = "elgamal-256"
	scalarBase = 100
	chunkSize  = 31
	pointSize  = 32
	blockSize  = 4 * pointSize
	headerSize = 4
)

var (
	curveP  = mustBig("8000000000000000000000000000000000000000​000000000000000000000431")
	curveA  = big.NewInt(7)
	curveB  = mustBig("5FBFF498AA938CE739B8E022FBAFEF40563F6E6A​3472FC2A514C0CE9DAE23B7E")
	curveQ  = mustBig("8000000000000000000000000000000150FE8A18​92976154C59CFC193ACCF5B3")
	curveGx = big.NewInt(2)
	curveGy = mustBig("08E2A8A0E65147D4BD6316030E16D19C85C97F0A​9CA267122B96ABBCEA7E8FC8")
)

func mustBig(hex string) *big.Int {
	value, ok := new(big.Int).SetString(hex, 16)
	if !ok {
		panic("elgamal: invalid curve constant " + hex)
	}
	return value
}

type point struct {
	x   *big.Int
	y   *big.Int
	inf bool
}

var pointAtInfinity = &point{inf: true}

func generator() *point {
	return &point{x: curveGx, y: curveGy}
}

func (p *point) neg() *point {
	if p.inf {
		return p
	}
	return &point{x: p.x, y: new(big.Int).Sub(curveP, p.y)}
}

func add(p, q *point) *point {
	switch {
	case p.inf:
		return q
	case q.inf:
		return p
	case p.x.Cmp(q.x) == 0 && p.y.Cmp(q.y) == 0:
		return double(p)
	case p.x.Cmp(q.x) == 0:
		return pointAtInfinity
	}

	lambda := new(big.Int).Sub(q.y, p.y)
	den := new(big.Int).Sub(q.x, p.x)
	lambda.Mul(lambda, new(big.Int).ModInverse(den, curveP))
	lambda.Mod(lambda, curveP)

	x := new(big.Int).Mul(lambda, lambda)
	x.Sub(x, p.x)
	x.Sub(x, q.x)
	x.Mod(x, curveP)

	y := new(big.Int).Sub(p.x, x)
	y.Mul(y, lambda)
	y.Sub(y, p.y)
	y.Mod(y, curveP)

	return &point{x: x, y: y}
}

func double(p *point) *point {
	if p.inf || p.y.Sign() == 0 {
		return pointAtInfinity
	}

	lambda := new(big.Int).Mul(p.x, p.x)
	lambda.Mul(lambda, big.NewInt(3))
	lambda.Add(lambda, curveA)
	lambda.Mul(lambda, new(big.Int).ModInverse(new(big.Int).Lsh​(p.y, 1), curveP))
	lambda.Mod(lambda, curveP)

	x := new(big.Int).Mul(lambda, lambda)
	x.Sub(x, new(big.Int).Lsh(p.x, 1))
	x.Mod(x, curveP)

	y := new(big.Int).Sub(p.x, x)
	y.Mul(y, lambda)
	y.Sub(y, p.y)
	y.Mod(y, curveP)

	return &point{x: x, y: y}
}

func scalarMult(k *big.Int, p *point) *point {
	result := pointAtInfinity
	addend := p
	for i := 0; i < k.BitLen(); i++ {
		if k.Bit(i) == 1 {
			result = add(result, addend)
		}
		addend = double(addend)
	}
	return result
}

func onCurve(p *point) bool {
	if p == nil || p.inf || p.x == nil || p.y == nil {
		return false
	}
	if p.x.Sign() < 0 || p.x.Cmp(curveP) >= 0 || p.y.Sign() < 0​ || p.y.Cmp(curveP) >= 0 {
		return false
	}

	left := new(big.Int).Mul(p.y, p.y)
	left.Mod(left, curveP)

	right := new(big.Int).Mul(p.x, p.x)
	right.Mul(right, p.x)
	right.Add(right, new(big.Int).Mul(curveA, p.x))
	right.Add(right, curveB)
	right.Mod(right, curveP)

	return left.Cmp(right) == 0
}

func curveRHS(x *big.Int) *big.Int {
	rhs := new(big.Int).Mul(x, x)
	rhs.Mul(rhs, x)
	rhs.Add(rhs, new(big.Int).Mul(curveA, x))
	rhs.Add(rhs, curveB)
	rhs.Mod(rhs, curveP)
	return rhs
}

func legendre(n *big.Int) int {
	exponent := new(big.Int).Rsh(new(big.Int).Sub(curveP, big.NewInt(1)), 1)
	result := new(big.Int).Exp(n, exponent, curveP)
	switch {
	case result.Cmp(big.NewInt(1)) == 0:
		return 1
	case result.Sign() == 0:
		return 0
	default:
		return -1
	}
}

func sqrtModP(n *big.Int) *big.Int {
	n = new(big.Int).Mod(n, curveP)
	if n.Sign() == 0 {
		return big.NewInt(0)
	}
	if legendre(n) != 1 {
		return nil
	}

	q := new(big.Int).Sub(curveP, big.NewInt(1))
	shift := 0
	for q.Bit(0) == 0 {
		q.Rsh(q, 1)
		shift++
	}

	z := big.NewInt(2)
	for legendre(z) != -1 {
		z.Add(z, big.NewInt(1))
	}

	m := shift
	c := new(big.Int).Exp(z, q, curveP)
	t := new(big.Int).Exp(n, q, curveP)
	x := new(big.Int).Exp(n, new(big.Int).Rsh(new(big.Int).Add(​q, big.NewInt(1)), 1), curveP)

	for t.Cmp(big.NewInt(1)) != 0 {
		i := 1
		tt := new(big.Int).Mul(t, t)
		tt.Mod(tt, curveP)
		for tt.Cmp(big.NewInt(1)) != 0 {
			tt.Mul(tt, tt)
			tt.Mod(tt, curveP)
			i++
		}
		b := new(big.Int).Exp(c, new(big.Int).Lsh(big.NewInt(1), u​int(m-i-1)), curveP)
		x.Mul(x, b)
		x.Mod(x, curveP)
		c.Mul(b, b)
		c.Mod(c, curveP)
		t.Mul(t, c)
		t.Mod(t, curveP)
		m = i
	}

	return x
}

func encodeMessage(m *big.Int) (*point, error) {
	for j := 0; j < scalarBase; j++ {
		x := new(big.Int).Mul(m, big.NewInt(scalarBase))
		x.Add(x, big.NewInt(int64(j)))
		if x.Cmp(curveP) >= 0 {
			break
		}
		y := sqrtModP(curveRHS(x))
		if y != nil {
			return &point{x: x, y: y}, nil
		}
	}
	return nil, errors.New("elgamal: cannot encode block as a curve point")
}

func randomScalar() (*big.Int, error) {
	limit := new(big.Int).Sub(curveQ, big.NewInt(1))
	k, err := rand.Int(rand.Reader, limit)
	if err != nil {
		return nil, err
	}
	return k.Add(k, big.NewInt(1)), nil
}

type PublicKey struct {
	X *big.Int
	Y *big.Int
}

func (k *PublicKey) Valid() bool {
	if k == nil || k.X == nil || k.Y == nil {
		return false
	}
	return onCurve(&point{x: k.X, y: k.Y})
}

type PrivateKey struct {
	D      *big.Int
	Public PublicKey
}

func GenerateKey() (*PrivateKey, error) {
	d, err := randomScalar()
	if err != nil {
		return nil, fmt.Errorf("elgamal: cannot generate private key: %w", err)
	}

	public := scalarMult(d, generator())

	return &PrivateKey{
		D:      d,
		Public: PublicKey{X: public.x, Y: public.y},
	}, nil
}

func (k *PublicKey) Encrypt(plaintext []byte) ([]byte, error) {
	if !k.Valid() {
		return nil, errors.New("elgamal: invalid public key")
	}

	padded := headerSize + len(plaintext)
	padded += (chunkSize - padded%chunkSize) % chunkSize
	payload := make([]byte, padded)
	binary.BigEndian.PutUint32(payload, uint32(len(plaintext)))
	copy(payload[headerSize:], plaintext)

	chunks := padded / chunkSize
	out := make([]byte, 0, chunks*blockSize)

	for i := 0; i < chunks; i++ {
		m := new(big.Int).SetBytes(payload[i*chunkSize : (i+1)*chunkSize])

		msgPoint, err := encodeMessage(m)
		if err != nil {
			return nil, err
		}

		eph, err := randomScalar()
		if err != nil {
			return nil, fmt.Errorf("elgamal: cannot generate ephemera​l key: %w", err)
		}

		c1 := scalarMult(eph, generator())
		c2 := add(msgPoint, scalarMult(eph, &point{x: k.X, y: k.Y}))

		block := make([]byte, 0, blockSize)
		block = append(block, c1.x.FillBytes(make([]byte, pointSize))...)
		block = append(block, c1.y.FillBytes(make([]byte, pointSize))...)
		block = append(block, c2.x.FillBytes(make([]byte, pointSize))...)
		block = append(block, c2.y.FillBytes(make([]byte, pointSize))...)
		out = append(out, block...)
	}

	return out, nil
}

func (k *PrivateKey) Decrypt(ciphertext []byte) ([]byte, error) {
	if k == nil || k.D == nil || k.D.Sign() <= 0 || k.D.Cmp(curveQ) >= 0 {
		return nil, errors.New("elgamal: invalid private key")
	}
	if len(ciphertext) == 0 || len(ciphertext)%blockSize != 0 {
		return nil, fmt.Errorf("elgamal: invalid ciphertext length​: got %d bytes, want a multiple of %d", len(ciphertext), blo​ckSize)
	}

	chunks := len(ciphertext) / blockSize
	data := make([]byte, 0, chunks*chunkSize)

	for i := 0; i < chunks; i++ {
		block := ciphertext[i*blockSize : (i+1)*blockSize]
		c1 := &point{x: new(big.Int).SetBytes(block[0:pointSize]),​ y: new(big.Int).SetBytes(block[pointSize : 2*pointSize])}
		c2 := &point{x: new(big.Int).SetBytes(block[2*pointSize : ​3*pointSize]), y: new(big.Int).SetBytes(block[3*pointSize:])​}

		if !onCurve(c1) || !onCurve(c2) {
			return nil, errors.New("elgamal: ciphertext block is not ​a valid curve point")
		}

		m := add(c2, scalarMult(k.D, c1).neg())
		if m.inf {
			return nil, errors.New("elgamal: cannot recover the message point")
		}

		value := new(big.Int).Div(m.x, big.NewInt(scalarBase))
		if value.BitLen() > chunkSize*8 {
			return nil, errors.New("elgamal: invalid message block in ciphertext")
		}
		data = append(data, value.FillBytes(make([]byte, chunkSize))...)
	}

	payloadLength := int(binary.BigEndian.Uint32(data[:headerSize]))
	expected := (headerSize + payloadLength + chunkSize - 1) / chunkSize
	if chunks != expected {
		return nil, errors.New("elgamal: payload length does not m​atch the ciphertext size")
	}

	return data[headerSize : headerSize+payloadLength], nil
}
```
  ]
  

]
