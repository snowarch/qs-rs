#pragma once
// Small Qt helpers that cxx-qt-lib does not expose. Kept header-only and minimal.
#include <QtCore/QCoreApplication>
#include <QtCore/QCryptographicHash>
#include <QtCore/QDateTime>
#include <QtCore/QMetaObject>
#include <QtCore/QSemaphore>
#include <QtCore/QThread>
#include <QtCore/QTimer>
#include <QtCore/QVariant>
#include <QtGui/QColor>
#include <QtGui/QGuiApplication>
#include <QtGui/QIcon>
#include <QtGui/QImage>
#include <QtGui/QImageReader>
#include <QtGui/QPainter>
#include <QtGui/QPixmap>
#include <QtQml/QQmlEngine>
#include <QtQuick/QQuickImageProvider>
#include <atomic>
#include <memory>
#include "rust/cxx.h"

namespace qsrs {
inline QVariant null_variant() { return QVariant::fromValue(nullptr); }

inline QString qt_version() { return QString::fromLatin1(qVersion()); }

inline QString md5_hex(const QString& s) {
	return QString(QCryptographicHash::hash(s.toUtf8(), QCryptographicHash::Md5).toHex());
}

inline bool has_theme_icon(const QString& name) { return QIcon::hasThemeIcon(name); }
// What the compositor last said is held, with no key event needed.
inline int held_modifiers() { return static_cast<int>(QGuiApplication::queryKeyboardModifiers()); }

inline QDateTime datetime_from_ms(int64_t ms) { return QDateTime::fromMSecsSinceEpoch(static_cast<qint64>(ms)); }

// Single-shot wall-clock wake-up bound to `target`'s lifetime (cancelled automatically if destroyed).
inline void schedule_clock(QObject* target, int32_t delayMs, uint64_t generation) {
	if (!target) return;
	QTimer::singleShot(std::max<int>(1, delayMs), target, [target, generation] {
		QMetaObject::invokeMethod(target, "_qsTick", Qt::DirectConnection, Q_ARG(std::uint64_t, generation));
	});
}

// image://icon/<name>[?path=<dir>|?fallback=<name>], same scheme as Quickshell.
//
// An asynchronous Image asks from Qt's image thread, but the icon theme is one for the process and guards nothing: KDE's
// loader read there while the GUI thread used it too took the shell down. The GUI thread always reads it.
class IconImageProvider: public QQuickImageProvider {
	std::shared_ptr<std::atomic_bool> closing;

public:
	explicit IconImageProvider(std::shared_ptr<std::atomic_bool> closing):
	    QQuickImageProvider(QQuickImageProvider::Pixmap), closing(std::move(closing)) {}

	QPixmap requestPixmap(const QString& id, QSize* size, const QSize& requestedSize) override {
		QPixmap pixmap;
		auto* app = QCoreApplication::instance();
		if (!app || QThread::currentThread() == app->thread()) pixmap = read(id, requestedSize);
		else {
			struct Answer {
				QSemaphore ready;
				QPixmap pixmap;
			};
			auto answer = std::make_shared<Answer>();
			QMetaObject::invokeMethod(app, [answer, id, requestedSize] {
				answer->pixmap = read(id, requestedSize);
				answer->ready.release();
			}, Qt::QueuedConnection);
			// The GUI thread waits for this one when it takes the engine down.
			while (!answer->ready.tryAcquire(1, 20)) if (*closing) return {};
			pixmap = answer->pixmap;
		}
		if (size) *size = pixmap.size();
		return pixmap;
	}

private:
	static QPixmap read(const QString& id, const QSize& requestedSize) {
		QString iconName = id, fallbackName, path;
		if (auto i = id.indexOf("?path="); i != -1) {
			iconName = id.sliced(0, i);
			path = QString("/%1/%2").arg(id.sliced(i + 6), iconName.sliced(iconName.lastIndexOf('/') + 1));
		} else if (auto j = id.indexOf("?fallback="); j != -1) {
			iconName = id.sliced(0, j);
			fallbackName = id.sliced(j + 10);
		}
		auto icon = QIcon::fromTheme(iconName);
		if (icon.isNull() && !fallbackName.isEmpty()) icon = QIcon::fromTheme(fallbackName);
		// Themes that draw only symbolic generics (WhiteSur has application-x-executable-symbolic alone) would
		// otherwise give the missing-icon checker for every app without an icon of its own.
		if (icon.isNull() && !fallbackName.isEmpty()) icon = QIcon::fromTheme(fallbackName + QStringLiteral("-symbolic"));
		if (icon.isNull() && !path.isEmpty()) icon = QIcon(QPixmap(path));
		auto target = requestedSize.isValid() ? requestedSize : QSize(100, 100);
		if (target.width() == 0 || target.height() == 0) target = QSize(2, 2);
		auto pixmap = icon.pixmap(target.width(), target.height());
		if (pixmap.isNull()) {
			qWarning() << "Could not load icon" << id << "at size" << target << "from request";
			auto w = std::max(target.width() + target.width() % 2, 2);
			auto h = std::max(target.height() + target.height() % 2, 2);
			pixmap = QPixmap(w, h);
			pixmap.fill(QColorConstants::Black);
			QPainter p(&pixmap);
			p.fillRect(w / 2, 0, w / 2, h / 2, QColor(0xd900d8));
			p.fillRect(0, h / 2, w / 2, h / 2, QColor(0xd900d8));
		}
		return pixmap;
	}
};

inline void install_image_providers(QQmlEngine& engine) {
	auto closing = std::make_shared<std::atomic_bool>(false);
	QObject::connect(&engine, &QObject::destroyed, [closing] { *closing = true; });
	engine.addImageProvider("icon", new IconImageProvider(closing));
}
// ARGB pixels of an image file, optionally cropped and downscaled (keeping aspect) so neither side
// exceeds `rescale`. Reentrant: safe to call from worker threads.
// The decoder crops and shrinks while it reads (JPEG skips most of the work at 1/2, 1/4 or 1/8 size):
// a 6336x2688 wallpaper read whole for a 10 px quantizer was 136 ms, 44 ms this way.
inline rust::Vec<uint32_t> load_pixels(const QString& path, int32_t x, int32_t y, int32_t w, int32_t h, double rescale) {
	rust::Vec<uint32_t> out;
	QImageReader reader(path);
	const QSize full = reader.size();
	QRect clip = w > 0 && h > 0 ? QRect(x, y, w, h) : QRect();
	if (clip.isValid() && full.isValid()) clip = clip.intersected(QRect(QPoint(0, 0), full));
	if (clip.isValid()) reader.setClipRect(clip);
	const QSize region = clip.isValid() ? clip.size() : full;
	if (rescale > 0 && region.isValid() && (region.width() > rescale || region.height() > rescale)) {
		reader.setScaledSize(region.scaled(int(rescale), int(rescale), Qt::KeepAspectRatio).expandedTo(QSize(1, 1)));
	}
	auto image = reader.read();
	if (image.isNull()) return out;
	if (rescale > 0 && (image.width() > rescale || image.height() > rescale)) {
		image = image.scaled(int(rescale), int(rescale), Qt::KeepAspectRatio, Qt::SmoothTransformation);
	}
	image = image.convertToFormat(QImage::Format_ARGB32);
	out.reserve(size_t(image.width()) * image.height());
	for (int iy = 0; iy < image.height(); iy++) {
		auto* line = reinterpret_cast<const QRgb*>(image.constScanLine(iy));
		for (int ix = 0; ix < image.width(); ix++) out.push_back(line[ix]);
	}
	return out;
}
} // namespace qsrs
