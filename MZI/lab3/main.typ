#import "lib/stp2024.typ"
#show: stp2024.template

#include "Title.typ"

#counter(page).update(2)

#stp2024.full_outline()

= Постановка задачи

Целью лабораторной работы является изучение асимметричной криптографии на примере криптосистемы Рабина, а также практическая реализация криптостойкого программного средства шифрования и расшифрования текстовых файлов на языке программирования Go.

В рамках работы требуется:
- изучить теоретические основы криптосистемы Рабина, включая процедуры генерации ключей, шифрования и расшифрования;
- реализовать генерацию открытого и закрытого ключей;
- реализовать программное средство шифрования и расшифрования текстовых файлов;
- протестировать корректность реализации на примерах шифрования и расшифрования данных.

= Краткие теоретические сведения

== Общие сведения

Криптосистема Рабина -- криптографическая система с открытым ключом, безопасность которой обеспечивается сложностью извлечения квадратных корней в кольце вычетов по модулю составного числа. Как и в системе RSA, стойкость системы обусловлена сложностью разложения больших чисел на простые множители.

Система, как и любая асимметричная криптосистема, использует открытый и закрытый ключи. Открытый ключ применяется для шифрования сообщений и может быть опубликован для всеобщего обозрения, закрытый ключ необходим для расшифрования и должен быть известен только получателю.

Общий вид криптосистемы Рабина представлен на рисунке @risunok.
#figure(
  caption : [Общий вид криптосистемы Рабина],
  image(
    width:45%,
    "risunok3.png"
  )
) <risunok>

Особенностью системы является то, что одно и то же зашифрованное сообщение может быть расшифровано четырьмя способами: в процессе расшифрования вычисляются четыре возможных значения открытого текста, среди которых необходимо выбрать истинное.

== Генерация ключа

Процесс генерации ключей следующий:
+ Выбираются два больших простых числа p и q, каждое из которых при делении на четыре даёт в остатке три, причём числа должны различаться между собой.
+ Вычисляется число n, равное произведению выбранных чисел.
+ Число n объявляется открытым ключом, а числа p и q -- закрытым.

Пример. Пусть p = 7 и q = 11. Тогда открытым ключом будет число n = 77, а закрытым -- числа 7 и 11. Отправители шифруют сообщение, используя открытый ключ, а получатель расшифровывает его с помощью закрытого. Приведённые ключи непригодны для практического использования, поскольку число 77 легко раскладывается на простые множители.

== Шифрование

Исходное сообщение шифруется с помощью открытого ключа n путём возведения его числового представления в квадрат и взятия остатка от деления результата на число n. Благодаря использованию одного умножения по модулю скорость шифрования в системе Рабина выше, чем в системе RSA, даже при небольшой экспоненте последней.

== Расшифрование

Для расшифрования необходим закрытый ключ, то есть числа p и q. Сначала с помощью обобщённого алгоритма Евклида из соотношения между p и q находятся вспомогательные коэффициенты. Затем, используя китайскую теорему об остатках, вычисляются четыре числа, каждое из которых является квадратным корнем из зашифрованного значения по модулю n. Одно из этих чисел и есть истинный открытый текст.

= Ход работы

Реализация выполнена на языке программирования Go. Программа организована в виде набора пакетов: пакет asym определяет интерфейсы открытого и закрытого ключа, пакет rabin содержит реализацию криптосистемы Рабина, а пакеты config и app обеспечивают разбор аргументов командной строки и выполнение операций шифрования и расшифрования.

Интерфейс открытого ключа определяет метод шифрования, интерфейс закрытого ключа -- метод расшифрования. Каждый интерфейс принимает и возвращает байтовые последовательности.

Открытый ключ представлен структурой, хранящей модуль n. При шифровании входные данные разбиваются на блоки, размер которых меньше размера модуля. Для каждого блока формируется слово, состоящее из служебного маркера, байта длины и непосредственно данных блока. Полученное число возводится в квадрат, после чего берётся остаток от деления на модуль; результат записывается как блок шифротекста. Количество таких преобразований соответствует числу блоков в исходном сообщении.

Закрытый ключ хранит простые делители p и q, а также два вспомогательных коэффициента, для которых выполняется контрольное соотношение с этими делителями. При расшифровании для каждого блока шифротекста вычисляются четыре квадратных корня по модулю n с использованием китайской теоремы об остатках. Из четырёх найденных корней выбирается тот, который начинается со служебного маркера, а по длине данных и нулевому заполнению восстанавливается исходный блок открытого текста.

Генерация ключей выполняется отдельной функцией. Для каждого из двух чисел порождается случайное простое число заданной разрядности, после чего проверяется условие на остаток от деления на четыре; генерация повторяется, пока оба числа не будут удовлетворять требованиям и различаться. Затем вычисляется модуль как произведение чисел и находятся коэффициенты, для которых выполняется контрольное соотношение. Размер модуля задаётся в битах и влияет на количество байт данных в одном блоке.

Ключи сохраняются и загружаются из текстовых файлов. Каждая строка файла содержит имя поля, знак равенства и значение числа в шестнадцатеричном представлении. Открытый ключ содержит только модуль, закрытый -- модуль, простые делители и вспомогательные коэффициенты. При чтении ключа проверяется наличие всех обязательных полей и положительность значений, для закрытого ключа дополнительно проверяется контрольное соотношение. Открытый ключ сохраняется с доступом на чтение для всех, закрытый -- только для владельца файла.

Работа программы управляется аргументами командной строки. Выбирается семейство асимметричных алгоритмов, режим шифрования или расшифрования, задаются пути к входному и выходному файлам. Возможно несколько способов указания ключей: загрузка готовых ключей из файлов либо генерация новой пары ключей с заданной разрядностью. Для шифрования требуется открытый ключ, для расшифрования -- закрытый; неправильное использование ключей и повреждённые или неполные файлы отбрасываются с сообщением об ошибке.

Корректность реализации проверяется модульными тестами. Выполняется циклическое тестирование «шифрование -- расшифрование» на сообщениях различной длины, включая пустые, короткие и сообщения, длиннее одного блока, а также проверяются ошибочные ситуации: неверные и повреждённые ключи, некорректные режимы и несоответствие длины шифротекста размеру блока.

#pagebreak()
#stp2024.heading_unnumbered[Заключение]

В ходе выполнения лабораторной работы была изучена криптосистема Рабина: процедуры генерации ключей, шифрования и расшифрования, а также особенности выбора истинного сообщения из четырёх возможных значений. На языке программирования Go было реализовано программное средство шифрования и расшифрования текстовых файлов.

Проведённое тестирование подтвердило корректность реализации: шифрование и последующее расшифрование восстанавливают исходные данные, а повреждённые ключи и некорректные входные данные корректно отбрасываются.

Таким образом, поставленные цели и задачи были достигнуты. Реализация криптосистемы Рабина позволила получить практический опыт работы с асимметричной криптографией и понять принципы построения систем с открытым ключом.

#stp2024.appendix(type:[обязательное], title:[Листинг программного кода])[

  // TODO: вставить листинг исходного кода программы
  #stp2024.listing[Исходный код программы][
    ```
    package rabin

import (
	"errors"
	"math/big"
)

const blockMarker = 0x02

type PublicKey struct {
	N *big.Int
}

func (k *PublicKey) Encrypt(plaintext []byte) ([]byte, error) {
	if k.N == nil || k.N.Sign() <= 0 {
		return nil, errors.New("rabin: invalid public key")
	}

	nBytes := (k.N.BitLen() + 7) / 8
	dataBytes := nBytes - 2
	if dataBytes < 1 {
		return nil, errors.New("rabin: key is too small")
	}

	if len(plaintext) == 0 {
		return nil, nil
	}

	out := make([]byte, 0, ((len(plaintext)+dataBytes-1)/dataBytes)*nBytes)
	for offset := 0; offset < len(plaintext); offset += dataBytes {
		end := offset + dataBytes
		if end > len(plaintext) {
			end = len(plaintext)
		}
		chunk := plaintext[offset:end]

		mBytes := make([]byte, nBytes)
		mBytes[0] = blockMarker
		mBytes[1] = byte(len(chunk))
		copy(mBytes[2:], chunk)

		m := new(big.Int).SetBytes(mBytes)
		if m.Cmp(k.N) >= 0 {
			return nil, errors.New("rabin: block >= n; increase key size")
		}

		c := new(big.Int).Exp(m, big.NewInt(2), k.N)

		cBytes := c.FillBytes(make([]byte, nBytes))
		out = append(out, cBytes...)
	}

	return out, nil
}

type PrivateKey struct {
	Public PublicKey

	P  *big.Int
	Q  *big.Int
	Yp *big.Int
	Yq *big.Int
}

func (k *PrivateKey) Decrypt(ciphertext []byte) ([]byte, error) {
	if k.P == nil || k.Q == nil || k.Public.N == nil {
		return nil, errors.New("rabin: invalid private key")
	}
	if len(ciphertext) == 0 {
		return nil, nil
	}

	nBytes := (k.Public.N.BitLen() + 7) / 8
	if len(ciphertext)%nBytes != 0 {
		return nil, errors.New("rabin: ciphertext length is not a multiple of block size")
	}

	var out []byte
	for offset := 0; offset < len(ciphertext); offset += nBytes {
		c := new(big.Int).SetBytes(ciphertext[offset : offset+nBytes])

		roots, err := k.squareRoots(c)
		if err != nil {
			return nil, err
		}

		block, err := selectBlock(roots, nBytes)
		if err != nil {
			return nil, err
		}
		out = append(out, block...)
	}

	return out, nil
}

func (k *PrivateKey) squareRoots(c *big.Int) ([]*big.Int, error) {
	p, q, n := k.P, k.Q, k.Public.N

	if c.Cmp(n) >= 0 {
		return nil, errors.New("rabin: ciphertext block >= n")
	}

	expP := new(big.Int).Add(p, big.NewInt(1))
	expP.Rsh(expP, 2)
	mP := new(big.Int).Exp(c, expP, p)

	expQ := new(big.Int).Add(q, big.NewInt(1))
	expQ.Rsh(expQ, 2)
	mQ := new(big.Int).Exp(c, expQ, q)

	t1 := new(big.Int).Mul(k.Yp, p)
	t1.Mul(t1, mQ)

	t2 := new(big.Int).Mul(k.Yq, q)
	t2.Mul(t2, mP)

	r := new(big.Int).Add(t1, t2)
	r.Mod(r, n)

	negR := new(big.Int).Sub(n, r)
	if negR.Sign() == 0 || negR.Cmp(n) == 0 {
		negR.SetInt64(0)
	}

	s := new(big.Int).Sub(t1, t2)
	s.Mod(s, n)

	negS := new(big.Int).Sub(n, s)
	if negS.Sign() == 0 || negS.Cmp(n) == 0 {
		negS.SetInt64(0)
	}

	return []*big.Int{r, negR, s, negS}, nil
}

func selectBlock(roots []*big.Int, nBytes int) ([]byte, error) {
	dataBytes := nBytes - 2
	if dataBytes < 1 {
		return nil, errors.New("rabin: key is too small")
	}

	for _, r := range roots {
		rBytes := r.FillBytes(make([]byte, nBytes))
		if rBytes[0] != blockMarker {
			continue
		}

		dataLen := int(rBytes[1])
		if dataLen < 0 || dataLen > dataBytes {
			continue
		}

		validTail := true
		for i := 2 + dataLen; i < nBytes; i++ {
			if rBytes[i] != 0 {
				validTail = false
				break
			}
		}
		if !validTail {
			continue
		}

		return rBytes[2 : 2+dataLen], nil
	}
	return nil, errors.New("rabin: no valid root found")
}

package rabin

import (
	"errors"
	"fmt"
	"math/big"
	"os"
	"strings"
)

var privateKeyFields = []string{"n", "p", "q", "yp", "yq"}

const (
	privKeyFileMode = 0600
	pubKeyFileMode  = 0644
)

func (k *PublicKey) Save(path string) error {
	if k == nil || k.N == nil || k.N.Sign() <= 0 {
		return errors.New("rabin: cannot save an empty public key")
	}
	return writeBigInts(path, map[string]*big.Int{"n": k.N}, pubKeyFileMode)
}

func (k *PrivateKey) Save(path string) error {
	if k == nil || k.Public.N == nil || k.P == nil || k.Q == nil || k.Yp == nil || k.Yq == nil {
		return errors.New("rabin: cannot save an empty private key")
	}
	return writeBigInts(path, map[string]*big.Int{
		"n":  k.Public.N,
		"p":  k.P,
		"q":  k.Q,
		"yp": k.Yp,
		"yq": k.Yq,
	}, privKeyFileMode)
}

func LoadPublicKey(path string) (*PublicKey, error) {
	values, err := readBigInts(path, []string{"n"})
	if err != nil {
		return nil, err
	}
	if values["n"].Sign() <= 0 {
		return nil, fmt.Errorf("rabin: %s: non-positive modulus n", path)
	}
	return &PublicKey{N: values["n"]}, nil
}

func LoadPrivateKey(path string) (*PrivateKey, error) {
	values, err := readBigInts(path, privateKeyFields)
	if err != nil {
		return nil, err
	}

	k := &PrivateKey{
		Public: PublicKey{N: values["n"]},
		P:      values["p"],
		Q:      values["q"],
		Yp:     values["yp"],
		Yq:     values["yq"],
	}

	if k.P.Sign() <= 0 || k.Q.Sign() <= 0 || k.Public.N.Sign() <= 0 {
		return nil, fmt.Errorf("rabin: %s: modulus and primes must be positive", path)
	}

	check := new(big.Int).Mul(k.Yp, k.P)
	check.Add(check, new(big.Int).Mul(k.Yq, k.Q))
	if check.Cmp(big.NewInt(1)) != 0 {
		return nil, fmt.Errorf("rabin: %s: invalid key file: yp*p + yq*q != 1", path)
	}

	return k, nil
}

func writeBigInts(path string, fields map[string]*big.Int, mode os.FileMode) error {
	var b strings.Builder
	for _, name := range privateKeyFields {
		v, ok := fields[name]
		if !ok {
			continue
		}
		fmt.Fprintf(&b, "%s=%s\n", name, v.Text(16))
	}
	return os.WriteFile(path, []byte(b.String()), mode)
}

func readBigInts(path string, names []string) (map[string]*big.Int, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}

	values := make(map[string]*big.Int, len(names))
	found := make(map[string]bool, len(names))
	for _, line := range strings.Split(string(data), "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		name, value, ok := strings.Cut(line, "=")
		if !ok {
			continue
		}
		v, ok := new(big.Int).SetString(strings.TrimSpace(value), 16)
		if !ok {
			return nil, fmt.Errorf("rabin: %s: invalid number", path)
		}
		values[name] = v
		found[name] = true
	}

	for _, name := range names {
		if !found[name] {
			return nil, fmt.Errorf("rabin: %s: missing field %s", path, name)
		}
	}

	return values, nil
}

package rabin

import (
	"crypto/rand"
	"errors"
	"math/big"
)

func GenerateKey(bits int) (*PrivateKey, error) {
	if bits < 16 {
		return nil, errors.New("rabin: bits must be at least 16")
	}

	half := bits / 2

	p, err := generatePrime3mod4(half)
	if err != nil {
		return nil, err
	}

	var q *big.Int
	for {
		q, err = generatePrime3mod4(half)
		if err != nil {
			return nil, err
		}
		if p.Cmp(q) != 0 {
			break
		}
	}

	n := new(big.Int).Mul(p, q)

	yp := new(big.Int)
	yq := new(big.Int)
	new(big.Int).GCD(yp, yq, p, q)

	return &PrivateKey{
		Public: PublicKey{N: n},
		P:      p,
		Q:      q,
		Yp:     yp,
		Yq:     yq,
	}, nil
}

func generatePrime3mod4(bits int) (*big.Int, error) {
	for {
		p, err := rand.Prime(rand.Reader, bits)
		if err != nil {
			return nil, err
		}
		if p.Bit(0) == 1 && p.Bit(1) == 1 {
			return p, nil
		}
	}
}

package asym

type PublicKey interface {
	Encrypt(plaintext []byte) ([]byte, error)
}

type PrivateKey interface {
	Decrypt(ciphertext []byte) ([]byte, error)
}
    ```
  ]
]