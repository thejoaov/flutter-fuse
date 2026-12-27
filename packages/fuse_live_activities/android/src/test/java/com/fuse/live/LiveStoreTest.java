package com.fuse.live;

import org.json.JSONObject;
import org.junit.Test;
import static org.junit.Assert.*;

public final class LiveStoreTest {
    @Test public void restoreExtendSkipAndRejectStaleActions() throws Exception {
        long now = System.currentTimeMillis();
        JSONObject state = new JSONObject("{\"actions\":[{\"id\":\"more\",\"delta\":30000}," +
                "{\"id\":\"skip\",\"delta\":0}]}");
        state.put("last", now).put("deadline", now + 45000).put("idle", 600000)
                .put("presented", true).put("visible", true).put("revision", "start");
        assertFalse(LiveStore.apply(state, "unknown", now));
        assertTrue(LiveStore.apply(state, "more", now));
        assertNotEquals("start", state.getString("revision"));
        assertEquals(now + 75000, state.getLong("deadline"));
        assertEquals(now + 675000, LiveStore.hideAt(state));
        JSONObject restored = new JSONObject(state.toString());
        assertTrue(LiveStore.apply(restored, "skip", now + 1000));
        assertFalse(restored.has("deadline"));
        assertEquals(now + 601000, LiveStore.hideAt(restored));
        assertFalse(LiveStore.apply(restored, "more", now + 2000));
        assertFalse(LiveStore.apply(state, "more", now + 75000));
        state.put("dismissed", true);
        assertFalse(LiveStore.apply(state, "more", now));
    }
}
