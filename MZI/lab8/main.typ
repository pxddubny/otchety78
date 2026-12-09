#import "lib/stp2024.typ"
#show: stp2024.template

#include "Title.typ"

#counter(page).update(2)

#stp2024.full_outline()

= Постановка задачи

Целью лабораторной работы является изучение стеганографии в частотной области изображения и практическая реализация программного средства сокрытия и извлечения текстового сообщения в JPEG-изображении на основе дискретного косинусного преобразования.

В рамках работы требуется:
- изучить теоретические основы стеганографии и особенности формата JPEG;
- реализовать прямое и обратное дискретное косинусное преобразование для блоков 8 на 8;
- реализовать встраивание битов сообщения в коэффициенты ДКП методом квантования;
- реализовать повторение битов и мажоритарное голосование для повышения устойчивости;
- реализовать кадр с магическим числом, длиной и контрольной суммой;
- реализовать программное средство встраивания и извлечения сообщения;
- протестировать корректность работы, устойчивость к повторному JPEG-кодированию и обработку ошибок.

= Краткие теоретические сведения

== Общие сведения о стеганографии

Стеганография -- это область защиты информации, которая скрывает сам факт передачи сообщения. В отличие от криптографии, где посторонний видит зашифрованные данные, но не может их прочитать, стеганография помещает сообщение внутрь другого объекта, называемого контейнером, так чтобы наличие скрытых данных было трудно обнаружить.

В качестве контейнера могут использоваться тексты, аудиозаписи, изображения и видеофайлы. Для изображений наиболее удобными считаются форматы без потерь, однако распространение JPEG делает актуальной задачу сокрытия данных именно в JPEG. Формат JPEG использует сжатие с потерями, поэтому встраивание должно сохранять данные при повторном кодировании и квантовании.

== Представление JPEG и дискретное косинусное преобразование

Изображение JPEG обычно представлено в цветовой модели YCbCr, где Y -- яркостная составляющая, а Cb и Cr -- цветоразностные. Яркостная плоскость разбивается на блоки 8 на 8 пикселей, к каждому блоку применяется дискретное косинусное преобразование. Прямое ДКП переводит блок пространственных отсчётов в блок частотных коэффициентов:

$ F(u,v) = 1/4 alpha(u) alpha(v) sum_(x=0)^7 sum_(y=0)^7 f(x,y) cos((2x+1)u pi / 16) cos((2y+1)v pi / 16) $.

Обратное преобразование восстанавливает пространственные значения по формуле

$ f(x,y) = 1/4 sum_(u=0)^7 sum_(v=0)^7 alpha(u) alpha(v) F(u,v) cos((2x+1)u pi / 16) cos((2y+1)v pi / 16) $.

Коэффициент F(0,0) называется постоянной составляющей и определяет среднюю яркость блока. Остальные коэффициенты описывают изменение яркости с различной частотой. В JPEG коэффициенты квантуются, причём высокочастотные коэффициенты квантуются сильнее. Для стеганографии удобны коэффициенты средней частоты: они достаточно устойчивы к сжатию, но их изменение не так заметно, как изменение низкочастотных коэффициентов.

== Метод квантования

Для встраивания бита используется модуляция индекса квантования (QIM). Значение коэффициента c приводится к ближайшему числу, кратному шагу Delta:

$ q = round(c / Delta) $.

Чётность полученного индекса q кодирует бит: чётное значение соответствует нулю, нечётное -- единице. Если чётность исходного индекса уже совпадает с требуемым битом, коэффициент оставляется без изменения. Иначе выбирается соседнее значение q + 1 или q - 1, расположенное ближе к исходному коэффициенту, и коэффициент заменяется на q Delta.

В реализации шаг Delta равен 32. Порог изменения коэффициента составляет половину шага, то есть 16. Это означает, что повторное JPEG-кодирование с умеренным качеством вносит меньшие искажения и не меняет извлечённый бит. Извлечение выполняется по чётности округлённого значения c / Delta и не требует знания исходного изображения.

== Повторение и мажоритарное голосование

Каждый бит кадра повторяется восемь раз в последовательных коэффициентах. При извлечении восемь значений группируются, и решение принимается по большинству голосов: если единиц больше половины, извлекается единица, иначе ноль. Такое повторение повышает устойчивость к локальным искажениям, вызванным квантованием или изменением отдельных блоков изображения.

== Формат кадра и ёмкость контейнера

Скрываемые данные обрамляются кадром. Кадр содержит четырёхбайтовое магическое число STGJ, четырёхбайтовую длину данных в формате big-endian и четырёхбайтовую контрольную сумму CRC32. Общий размер заголовка составляет 12 байт. При извлечении сначала проверяется магическое число, затем длина, после чего вычисляется CRC32 и сравнивается с сохранённым значением. Несовпадение контрольной суммы означает повреждение скрытых данных.

В каждом блоке 8 на 8 используется 12 коэффициентов средней частоты с зигзаг-индексами от 4 до 15. Ёмкость изображения шириной W и высотой H определяется выражением

$ C = floor((ceil(W/8) ceil(H/8) 12) / 8 / 8) - 12 $

байт. Для контейнера 256 на 256 пикселей получается 1024 блока, 12288 коэффициентов, 1536 бит после восьмикратного повторения и 180 байт полезных данных после вычета заголовка.

= Ход работы

== Структура программы

Реализация выполнена на языке программирования Go с использованием только стандартной библиотеки. Программа состоит из трёх основных файлов. Файл main.go содержит разбор аргументов командной строки и функции запуска встраивания и извлечения. Файл stego.go содержит работу с кадром, QIM, блоками изображения, встраивание и извлечение. Файл dct.go содержит прямое и обратное дискретное косинусное преобразование. Модульные тесты находятся в файле lab8\_test.go, сценарные проверки -- в скрипте test.bash.

== Декодирование контейнера

Входной файл читается целиком и декодируется стандартным пакетом image/jpeg. Поддерживаются изображения в формате YCbCr и оттенки серого. Изображение в оттенках серого преобразуется в YCbCr: компонента Y заполняется значениями яркости, а компоненты Cb и Cr устанавливаются равными 128. Остальные форматы отвергаются с ошибкой «not a JPEG image».

Для изображения вычисляется сетка блоков: ширина и высота изображения делятся на 8 с округлением вверх. Частичные блоки по краям обрабатываются с повторением крайних пикселей при чтении. При записи пиксели, выходящие за границы изображения, пропускаются. Размеры изображения при встраивании не изменяются.

== Прямое и обратное ДКП

Перед вычислениями предварительно заполняется таблица косинусов для всех пар индексов от 0 до 7. Функция fdct8 выполняет двумерное преобразование по формуле прямого ДКП, а функция idct8 -- обратное преобразование. Нормировочные коэффициенты alpha равны 1 / sqrt(2) для нулевого индекса и 1 для остальных. Точность пары преобразований проверяется модульным тестом: после прямого и обратного ДКП значения блока восстанавливаются с погрешностью менее одной миллионной.

== Встраивание данных

Сообщение читается из файла, после чего формируется кадр: записываются магическое число STGJ, длина сообщения и CRC32. Кадр преобразуется в последовательность битов, каждый бит повторяется восемь раз. Полученная последовательность записывается в коэффициенты блоков. Для каждого блока вычисляется ДКП, затем последовательно обрабатываются 12 коэффициентов средней частоты, определяемых таблицей зигзаг-порядка. Значение коэффициента заменяется методом QIM, после чего выполняется обратное ДКП и блок записывается обратно в яркостную плоскость.

Перед встраиванием проверяется, что требуемое число коэффициентов не превышает ёмкость контейнера. Если сообщение не помещается, возвращается ошибка. Цветоразностные компоненты не изменяются, поэтому цвет изображения сохраняется. Результат сохраняется в новый JPEG-файл с заданным качеством, по умолчанию 90.

== Извлечение данных

При извлечении изображение декодируется и разбивается на блоки так же, как при встраивании. Для каждого блока вычисляется ДКП, из 12 коэффициентов средней частоты извлекаются биты по чётности округлённого значения. Затем выполняется группировка по восемь битов и мажоритарное голосование. Первые 32 бита кадра проверяются на совпадение с магическим числом STGJ. Если магическое число не совпадает, считается, что скрытых данных нет.

После проверки магического числа извлекается длина сообщения. Если длина превышает доступный объём кадра, возвращается ошибка повреждения. Далее вычисляется CRC32 данных и сравнивается со значением из заголовка. При несовпадении возвращается ошибка «hidden data is corrupted». Если проверки прошли успешно, сообщение записывается в выходной файл.

== Интерфейс командной строки

Режим работы задаётся флагом mode. Значение embed выполняет встраивание, значение extract -- извлечение. При встраивании обязательны флаги in, message и out, при извлечении -- флаги in и out. Качество результата задаётся флагом quality и должно находиться в диапазоне от 1 до 100.

При успешном встраивании программа выводит количество скрытых байт, пути к входному и выходному файлам, качество и ёмкость контейнера. При извлечении выводится количество извлечённых байт и пути к файлам. При любой ошибке сообщение выводится в стандартный поток ошибок, а программа завершается с ненулевым кодом возврата.

== Тестирование

Модульные тесты проверяют циклическое встраивание и извлечение для сообщений размером 0, 1, 47, 100, 500 и 3000 байт, качество 75, изображение 100 на 60 с некратными восьми размерами, точную ёмкость 36 байт для изображения 128 на 128 и переполнение на 37 байтах. Отдельно проверяются отсутствие скрытых данных в чистом контейнере, подача PNG вместо JPEG, повреждение скрытых данных и точность пары ДКП -- ОДКП.

Сценарий test.bash выполняет 14 проверок: пять успешных сценариев, включая малое, пустое и почти полное сообщение, качество 75 и проверку сигнатуры JPEG, а также девять отказов при чистом контейнере, PNG, переполнении ёмкости, отсутствии обязательных флагов, неизвестном режиме и недопустимом качестве.

#pagebreak()
#stp2024.heading_unnumbered[Заключение]

В ходе выполнения лабораторной работы были изучены основы стеганографии в частотной области изображения и особенности формата JPEG. На языке программирования Go была реализована пара прямого и обратного дискретного косинусного преобразования, метод квантования QIM, восьмикратное повторение битов с мажоритарным голосованием, а также кадр с магическим числом, длиной и контрольной суммой CRC32.

Проведённое тестирование подтвердило корректность реализации. Сообщения размером от нуля до нескольких тысяч байт успешно встраиваются и извлекаются, данные выживают при повторном JPEG-кодировании с качеством 75, а частичные блоки по краям изображения обрабатываются корректно. Чистый контейнер, PNG-файл, переполнение ёмкости и повреждённые данные корректно отвергаются.

Таким образом, поставленные цели и задачи были достигнуты. Реализация стеганографической системы позволила получить практический опыт работы с частотными преобразованиями изображений и понять, как выбор коэффициентов, шага квантования и кратности повторения влияет на устойчивость скрытых данных.

#stp2024.appendix(type:[обязательное], title:[Листинг программного кода])[

#set par(justify: false)
#show raw.where(block: true): it => {
  for line in it.text.split("\n") {
    if line == "" { linebreak() } else { text(size: 9pt, raw(line, block: false)); linebreak() }
  }
}

  #stp2024.listing[Точка входа и интерфейс командной строки][
```
package main

import (
	"bytes"
	"errors"
	"flag"
	"fmt"
	"image/jpeg"
	"os"
)

func main() {
	mode := flag.String("mode", "", "embed or extract")
	in := flag.String("in", "", "carrier or stego JPEG file")
	message := flag.String("message", "", "message file to hide (embed only)")
	out := flag.String("out", "", "output file")
	quality := flag.Int("quality", defaultQuality, "stego JPEG ​quality (1-100)")
	flag.Parse()
	if err := run(*mode, *in, *message, *out, *quality); err != nil {
		fmt.Fprintln(os.Stderr, "error:", err)
		os.Exit(1)
	}
}

func run(mode, in, message, out string, quality int) error {
	switch mode {
	case "embed":
		if in == "" || message == "" || out == "" {
			return errors.New("-mode embed requires -in, -message and -out")
		}
		if quality < 1 || quality > 100 {
			return errors.New("-quality must be between 1 and 100")
		}
		return runEmbed(in, message, out, quality)
	case "extract":
		if in == "" || out == "" {
			return errors.New("-mode extract requires -in and -out")
		}
		return runExtract(in, out)
	case "":
		return errors.New("-mode is required (embed or extract)")
	default:
		return fmt.Errorf("unknown mode %q: use embed or extract", mode)
	}
}

func runEmbed(in, message, out string, quality int) error {
	carrierData, err := os.ReadFile(in)
	if err != nil {
		return err
	}
	img, err := decodeJPEG(bytes.NewReader(carrierData))
	if err != nil {
		return fmt.Errorf("%s: %w", in, err)
	}
	data, err := os.ReadFile(message)
	if err != nil {
		return err
	}
	if err := embed(img, data); err != nil {
		return err
	}
	f, err := os.Create(out)
	if err != nil {
		return err
	}
	defer f.Close()
	if err := jpeg.Encode(f, img, &jpeg.Options{Quality: qualit​y}); err != nil {
		return err
	}
	fmt.Printf("hidden %d bytes in %s -> %s (quality %d, capaci​ty %d bytes)\n",
		len(data), in, out, quality, capacityBytes(img))
	return nil
}

func runExtract(in, out string) error {
	stegoData, err := os.ReadFile(in)
	if err != nil {
		return err
	}
	img, err := decodeJPEG(bytes.NewReader(stegoData))
	if err != nil {
		return fmt.Errorf("%s: %w", in, err)
	}
	data, err := extract(img)
	if err != nil {
		return err
	}
	if err := os.WriteFile(out, data, 0644); err != nil {
		return err
	}
	fmt.Printf("extracted %d bytes from %s -> %s\n", len(data), in, out)
	return nil
}
```
  ]
  #stp2024.listing[Кадр, QIM, встраивание и извлечение данных][
```
package main

import (
	"encoding/binary"
	"errors"
	"fmt"
	"hash/crc32"
	"image"
	"image/jpeg"
	"io"
	"math"
)

const (
	defaultQuality = 90
	frameHeader    = 12
	frameMagic     = "STGJ"
	qimStep        = 32.0
	repeat         = 8
	slotFirst      = 4
	slotCount      = 12
)

var (
	errNoData   = errors.New("no hidden data found")
	errNotJPEG  = errors.New("not a JPEG image")
	errCapacity = errors.New("message does not fit into the carrier")
	errCorrupt  = errors.New("hidden data is corrupted")
)

var zigzag = [64][2]int{
	{0, 0}, {0, 1}, {1, 0}, {2, 0}, {1, 1}, {0, 2}, {0, 3}, {1, 2},
	{2, 1}, {3, 0}, {4, 0}, {3, 1}, {2, 2}, {1, 3}, {0, 4}, {0, 5},
	{1, 4}, {2, 3}, {3, 2}, {4, 1}, {5, 0}, {6, 0}, {5, 1}, {4, 2},
	{3, 3}, {2, 4}, {1, 5}, {0, 6}, {0, 7}, {1, 6}, {2, 5}, {3, 4},
	{4, 3}, {5, 2}, {6, 1}, {7, 0}, {7, 1}, {6, 2}, {5, 3}, {4, 4},
	{3, 5}, {2, 6}, {1, 7}, {2, 7}, {3, 6}, {4, 5}, {5, 4}, {6, 3},
	{7, 2}, {7, 3}, {6, 4}, {5, 5}, {4, 6}, {3, 7}, {4, 7}, {5, 6},
	{6, 5}, {7, 4}, {7, 5}, {6, 6}, {5, 7}, {6, 7}, {7, 6}, {7, 7},
}

func decodeJPEG(r io.Reader) (*image.YCbCr, error) {
	img, err := jpeg.Decode(r)
	if err != nil {
		return nil, errNotJPEG
	}
	switch m := img.(type) {
	case *image.YCbCr:
		return m, nil
	case *image.Gray:
		return grayToYCbCr(m), nil
	default:
		return nil, errNotJPEG
	}
}

func grayToYCbCr(m *image.Gray) *image.YCbCr {
	b := m.Bounds()
	out := image.NewYCbCr(b, image.YCbCrSubsampleRatio420)
	for i := range out.Cb {
		out.Cb[i] = 128
	}
	for i := range out.Cr {
		out.Cr[i] = 128
	}
	for py := b.Min.Y; py < b.Max.Y; py++ {
		for px := b.Min.X; px < b.Max.X; px++ {
			out.Y[out.YOffset(px, py)] = m.GrayAt(px, py).Y
		}
	}
	return out
}

func blockGrid(img *image.YCbCr) (int, int) {
	b := img.Bounds()
	return (b.Dx() + 7) / 8, (b.Dy() + 7) / 8
}

func capacitySlots(img *image.YCbCr) int {
	bw, bh := blockGrid(img)
	return bw * bh * slotCount
}

func capacityBytes(img *image.YCbCr) int {
	n := capacitySlots(img)/repeat/8 - frameHeader
	if n < 0 {
		return 0
	}
	return n
}

func readBlock(img *image.YCbCr, bx, by int, block *[8][8]float64) {
	b := img.Bounds()
	for x := 0; x < 8; x++ {
		px := b.Min.X + bx*8 + x
		if px > b.Max.X-1 {
			px = b.Max.X - 1
		}
		for y := 0; y < 8; y++ {
			py := b.Min.Y + by*8 + y
			if py > b.Max.Y-1 {
				py = b.Max.Y - 1
			}
			block[x][y] = float64(img.Y[img.YOffset(px, py)])
		}
	}
}

func writeBlock(img *image.YCbCr, bx, by int, block *[8][8]float64) {
	b := img.Bounds()
	for x := 0; x < 8; x++ {
		px := b.Min.X + bx*8 + x
		if px > b.Max.X-1 {
			continue
		}
		for y := 0; y < 8; y++ {
			py := b.Min.Y + by*8 + y
			if py > b.Max.Y-1 {
				continue
			}
			v := math.Round(block[x][y])
			if v < 0 {
				v = 0
			}
			if v > 255 {
				v = 255
			}
			img.Y[img.YOffset(px, py)] = uint8(v)
		}
	}
}

func qimParity(q int64) byte {
	return byte(((q % 2) + 2) % 2)
}

func qimEmbed(c float64, bit byte) float64 {
	q := int64(math.Round(c / qimStep))
	if qimParity(q) == bit {
		return float64(q) * qimStep
	}
	up := math.Abs(c/qimStep - float64(q+1))
	down := math.Abs(c/qimStep - float64(q-1))
	if up < down {
		q++
	} else {
		q--
	}
	return float64(q) * qimStep
}

func qimBit(c float64) byte {
	return qimParity(int64(math.Round(c / qimStep)))
}

func buildFrame(data []byte) []byte {
	frame := make([]byte, frameHeader+len(data))
	copy(frame, frameMagic)
	binary.BigEndian.PutUint32(frame[4:], uint32(len(data)))
	binary.BigEndian.PutUint32(frame[8:], crc32.ChecksumIEEE(data))
	copy(frame[frameHeader:], data)
	return frame
}

func bytesToBits(frame []byte) []byte {
	bits := make([]byte, len(frame)*8)
	for i, v := range frame {
		for j := 0; j < 8; j++ {
			bits[i*8+j] = (v >> (7 - j)) & 1
		}
	}
	return bits
}

func bitsToBytes(bits []byte) []byte {
	out := make([]byte, len(bits)/8)
	for i := range out {
		var v byte
		for j := 0; j < 8; j++ {
			v = v<<1 | bits[i*8+j]&1
		}
		out[i] = v
	}
	return out
}

func embed(img *image.YCbCr, data []byte) error {
	bits := bytesToBits(buildFrame(data))
	slots := len(bits) * repeat
	capacity := capacitySlots(img)
	if slots > capacity {
		return fmt.Errorf("%w: need %d slots, capacity %d slots", ​errCapacity, slots, capacity)
	}
	bw, bh := blockGrid(img)
	s := 0
	var block [8][8]float64
	for by := 0; by < bh && s < slots; by++ {
		for bx := 0; bx < bw && s < slots; bx++ {
			readBlock(img, bx, by, &block)
			coeffs := fdct8(&block)
			for j := 0; j < slotCount && s < slots; j++ {
				u := zigzag[slotFirst+j][0]
				v := zigzag[slotFirst+j][1]
				coeffs[u][v] = qimEmbed(coeffs[u][v], bits[s/repeat])
				s++
			}
			spatial := idct8(&coeffs)
			writeBlock(img, bx, by, &spatial)
		}
	}
	return nil
}

func extract(img *image.YCbCr) ([]byte, error) {
	total := capacitySlots(img)
	if total < frameHeader*8*repeat {
		return nil, errNoData
	}
	slotBits := make([]byte, 0, total)
	bw, bh := blockGrid(img)
	var block [8][8]float64
	for by := 0; by < bh; by++ {
		for bx := 0; bx < bw; bx++ {
			readBlock(img, bx, by, &block)
			coeffs := fdct8(&block)
			for j := 0; j < slotCount; j++ {
				u := zigzag[slotFirst+j][0]
				v := zigzag[slotFirst+j][1]
				slotBits = append(slotBits, qimBit(coeffs[u][v]))
			}
		}
	}
	frameBits := make([]byte, 0, len(slotBits)/repeat)
	for i := 0; i+repeat <= len(slotBits); i += repeat {
		ones := 0
		for k := 0; k < repeat; k++ {
			ones += int(slotBits[i+k])
		}
		if ones*2 > repeat {
			frameBits = append(frameBits, 1)
		} else {
			frameBits = append(frameBits, 0)
		}
	}
	if len(frameBits) < frameHeader*8 {
		return nil, errNoData
	}
	if string(bitsToBytes(frameBits[:32])) != frameMagic {
		return nil, errNoData
	}
	length := binary.BigEndian.Uint32(bitsToBytes(frameBits[32:64]))
	if uint64(length) > uint64(len(frameBits)/8-frameHeader) {
		return nil, errCorrupt
	}
	frame := bitsToBytes(frameBits[:(frameHeader+int(length))*8])
	if crc32.ChecksumIEEE(frame[frameHeader:]) != binary.BigEnd​ian.Uint32(frame[8:12]) {
		return nil, errCorrupt
	}
	return frame[frameHeader:], nil
}
```
  ]
  #stp2024.listing[Прямое и обратное дискретное косинусное преобразование][
```
package main

import "math"

var dctCos [8][8]float64

func init() {
	for x := 0; x < 8; x++ {
		for u := 0; u < 8; u++ {
			dctCos[x][u] = math.Cos(float64(2*x+1) * float64(u) * math.Pi / 16)
		}
	}
}

func alpha(u int) float64 {
	if u == 0 {
		return 1 / math.Sqrt2
	}
	return 1
}

func fdct8(block *[8][8]float64) [8][8]float64 {
	var out [8][8]float64
	for u := 0; u < 8; u++ {
		for v := 0; v < 8; v++ {
			var sum float64
			for x := 0; x < 8; x++ {
				for y := 0; y < 8; y++ {
					sum += block[x][y] * dctCos[x][u] * dctCos[y][v]
				}
			}
			out[u][v] = 0.25 * alpha(u) * alpha(v) * sum
		}
	}
	return out
}

func idct8(coeffs *[8][8]float64) [8][8]float64 {
	var out [8][8]float64
	for x := 0; x < 8; x++ {
		for y := 0; y < 8; y++ {
			var sum float64
			for u := 0; u < 8; u++ {
				for v := 0; v < 8; v++ {
					sum += alpha(u) * alpha(v) * coeffs[u][v] * dctCos[x][u​] * dctCos[y][v]
				}
			}
			out[x][y] = 0.25 * sum
		}
	}
	return out
}
```
  ]

]
