#pragma once
// Conservative raster of a rectangle minus an odd-even polygonal opening.
// Match the Material contour's three half-pixel samples, so native blur
// never extends into its transparent opening. Emit canonical horizontal bands.
#include <QtCore/QList>
#include <QtCore/QPointF>
#include <QtCore/QRectF>
#include <QtCore/QSize>
#include <QtGui/QRegion>
#include <algorithm>
#include <cmath>
#include <utility>
#include <vector>

namespace qsContour {
inline QRegion outside(const QList<QPointF>& points, const QRectF& box, QSize clip) {
    if (points.isEmpty() || points.size() > 8192 || box.width() <= 0 || box.height() <= 0
        || clip.width() <= 0 || clip.height() <= 0 || clip.width() > 32768 || clip.height() > 32768)
        return {};
    const auto valid = [](double v) { return std::isfinite(v) && std::abs(v) <= 1e6; };
    if (!valid(box.x()) || !valid(box.y()) || !valid(box.width()) || !valid(box.height())) return {};
    for (const auto& p : points) if (!valid(p.x()) || !valid(p.y())) return {};
    const int xmin = std::max(0, int(std::ceil(box.x())));
    const int xmax = std::min(clip.width(), int(std::ceil(box.x() + box.width() - 1)));
    const int ymin = std::max(0, int(std::ceil(box.y())));
    const int ymax = std::min(clip.height(), int(std::ceil(box.y() + box.height() - 1)));
    if (xmax <= xmin || ymax <= ymin) return {};
    const int count = ymax - ymin;
    std::vector<unsigned char> changed(count, 0);
    changed[0] = 1;
    const auto mark = [&](int from, int to) {
        from = std::max(0, from - ymin);
        to = std::min(count - 1, to - ymin);
        for (int y = from; y <= to; ++y) changed[y] = 1;
    };
    for (qsizetype i = 0; i < points.size(); ++i) {
        const auto& a = points[i];
        const auto& b = points[(i + 1) % points.size()];
        if (a.y() == b.y()) continue;
        const double top = std::min(a.y(), b.y()) + box.y(), bottom = std::max(a.y(), b.y()) + box.y();
        if (a.x() != b.x()) mark(int(std::ceil(top - 1)), int(std::ceil(bottom)));
        else {
            mark(int(std::ceil(top - 1)), int(std::ceil(top)));
            mark(int(std::ceil(bottom - 1)), int(std::ceil(bottom)));
        }
    }
    using Span = std::pair<int, int>;
    struct Row {
        int y;
        std::vector<double> xs;
        std::vector<Span> holes;
    };
    std::vector<Row> rows;
    std::vector<int> next(count + 1, count);
    for (int y = 0; y < count; ++y) if (changed[y]) rows.push_back({y, {}, {}});
    int at = int(rows.size());
    next[count] = at;
    for (int y = count - 1; y >= 0; --y) {
        if (changed[y]) --at;
        next[y] = at;
    }
    for (int pass = 0; pass < 3; ++pass) {
        const double dy = (pass - 1) * 0.5;
        for (auto& row : rows) row.xs.clear();
        for (qsizetype i = 0; i < points.size(); ++i) {
            const auto& a = points[i];
            const auto& b = points[(i + 1) % points.size()];
            if (a.y() == b.y()) continue;
            const int lo = std::max(ymin, int(std::ceil(std::min(a.y(), b.y()) + box.y() - 0.5 - dy)));
            const int hi = std::min(ymax, int(std::ceil(std::max(a.y(), b.y()) + box.y() - 0.5 - dy)));
            if (lo >= hi) continue;
            for (int j = next[lo - ymin]; j < int(rows.size()) && rows[j].y < hi - ymin; ++j) {
                auto& row = rows[j];
                row.xs.push_back(box.x() + a.x() + (b.x() - a.x())
                    * (row.y + ymin + 0.5 + dy - box.y() - a.y()) / (b.y() - a.y()));
            }
        }
        for (auto& row : rows) {
            std::sort(row.xs.begin(), row.xs.end());
            for (size_t i = 0; i + 1 < row.xs.size(); i += 2) {
                const int l = std::clamp(int(std::floor(row.xs[i] - 1)) + 1, xmin, xmax);
                const int r = std::clamp(int(std::ceil(row.xs[i + 1])), xmin, xmax);
                if (r > l) row.holes.emplace_back(l, r);
            }
        }
    }
    QList<QRect> rects;
    std::vector<Span> previous, spans;
    int start = ymin;
    const auto flush = [&](int end) {
        for (const auto& [l, r] : previous)
            if (end > start) rects.append(QRect(l, start, r - l, end - start));
    };
    for (auto& row : rows) {
        std::sort(row.holes.begin(), row.holes.end());
        spans.clear();
        int cursor = xmin;
        for (const auto& [l, r] : row.holes) {
            if (l > cursor) spans.emplace_back(cursor, l);
            cursor = std::max(cursor, r);
        }
        if (cursor < xmax) spans.emplace_back(cursor, xmax);
        if (spans != previous) {
            flush(ymin + row.y);
            start = ymin + row.y;
            previous.swap(spans);
        }
    }
    flush(ymax);
    QRegion result;
    if (!rects.isEmpty()) result.setRects(rects.constData(), int(rects.size()));
    return result;
}
}
