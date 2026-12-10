#include "state.h"
#include <string.h>
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"

static ruview_state_t s_state;
static SemaphoreHandle_t s_lock;

void state_init(void)
{
    memset(&s_state, 0, sizeof(s_state));
    s_state.gw_rtt_ms = -1;
    s_state.internet_ms = -1;
    s_lock = xSemaphoreCreateMutex();
}

ruview_state_t *state_lock(void)
{
    xSemaphoreTake(s_lock, portMAX_DELAY);
    return &s_state;
}

void state_unlock(void) { xSemaphoreGive(s_lock); }

void state_copy(ruview_state_t *out)
{
    xSemaphoreTake(s_lock, portMAX_DELAY);
    *out = s_state;
    xSemaphoreGive(s_lock);
}
