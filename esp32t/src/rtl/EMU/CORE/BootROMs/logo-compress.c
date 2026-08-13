#include <assert.h>
#include <inttypes.h>
#include <stdio.h>
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#endif

static size_t literal_count;
static uint8_t literal_data[15];

static void emit(size_t repeat_count, uint8_t byte)
{
    uint8_t control = (repeat_count << 4) | literal_count;
    putchar(control);

    for (size_t i = 0; i < literal_count; i++) {
        putchar(literal_data[i]);
    }
    if (repeat_count != 0) {
        putchar(byte);
    }
    literal_count = 0;
}

static void add_run(size_t count, uint8_t byte)
{
    if (count == 1) {
        if (literal_count == 15) {
            emit(1, byte);
            return;
        }
        literal_data[literal_count++] = byte;
        return;
    }

    while (count > 15) {
        emit(15, byte);
        count -= 15;
    }
    if (count == 1) {
        if (literal_count == 15) {
            emit(1, byte);
            return;
        }
        literal_data[literal_count++] = byte;
    } else {
        emit(count, byte);
    }
}

int main(void)
{
    int current;
    int next;
    size_t count = 1;

#ifdef _WIN32
    _setmode(0, _O_BINARY);
    _setmode(1, _O_BINARY);
#endif

    current = getchar();
    assert(current != EOF);
    while ((next = getchar()) != EOF) {
        if (next == current) {
            count++;
        } else {
            add_run(count, (uint8_t)current);
            current = next;
            count = 1;
        }
    }

    add_run(count, (uint8_t)current);
    emit(0, 0);
    return 0;
}
