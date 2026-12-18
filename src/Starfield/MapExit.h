#pragma once

#include "Map/MapSessionState.h"

#include <chrono>
#include <utility>

class MapExit
{
public:
    using Clock = std::chrono::steady_clock;

    struct Result
    {
        bool quickEntrySet {false};
        bool exitDispatched {false};
    };

    bool AllowsAction(const MapSessionIdentity& identity) const
    {
        return identity.IsValid() && identity != m_pending;
    }

    [[nodiscard]] Result Dispatch(MapSessionIdentity identity, Clock::time_point now, auto&& isCurrent, auto&& dispatch)
    {
        if (!AllowsAction(identity) || !isCurrent()) {
            return {};
        }

        // Quick entry is best effort and can invalidate the movie. The Starmap
        // exit handler clears Wwise's State_Menu before closing the menu stack.
        const bool quickEntrySet = dispatch("DataMenu_SetMenuForQuickEntry");
        const bool exitDispatched = isCurrent() && dispatch("StarMapMenu_OnExitStarMap");
        if (exitDispatched) {
            m_pending = identity;
            m_deadline = now + std::chrono::seconds(2);
        }
        return {quickEntrySet, exitDispatched};
    }

    void OnClosed(const MapSessionIdentity& identity)
    {
        if (identity == m_pending) {
            m_pending = {};
        }
    }

    [[nodiscard]] MapSessionIdentity TakeTimeout(Clock::time_point now)
    {
        if (!m_pending.IsValid() || now <= m_deadline) {
            return {};
        }
        return std::exchange(m_pending, {});
    }

private:
    MapSessionIdentity m_pending;
    Clock::time_point m_deadline;
};
