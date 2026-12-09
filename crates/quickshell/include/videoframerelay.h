#pragma once

#include <QtCore/QElapsedTimer>
#include <QtCore/QPointer>
#include <QtMultimedia/QVideoFrame>
#include <QtMultimedia/QVideoSink>
#include <QtQml/qqml.h>
#include <algorithm>

// Fan out Qt's implicitly shared decoded frame, not a QImage or a readback.
// Each destination VideoOutput keeps its own render context; Qt Multimedia
// imports/converts the frame for that context and owns its lifetime.
class VideoFrameRelay : public QObject {
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(QVideoSink* source READ source WRITE setSource NOTIFY sourceChanged)
    Q_PROPERTY(QVideoSink* sink READ sink WRITE setSink NOTIFY sinkChanged)
    Q_PROPERTY(int maxFps READ maxFps WRITE setMaxFps NOTIFY maxFpsChanged)
    Q_PROPERTY(bool paused READ paused WRITE setPaused NOTIFY pausedChanged)
    Q_PROPERTY(bool ready READ ready NOTIFY readyChanged)

public:
    explicit VideoFrameRelay(QObject* parent = nullptr) : QObject(parent) { clock.start(); }
    ~VideoFrameRelay() override { QObject::disconnect(frameConnection); }

    QVideoSink* source() const { return from.data(); }
    QVideoSink* sink() const { return to.data(); }
    int maxFps() const { return fps; }
    bool paused() const { return frozen; }
    bool ready() const { return valid; }

    void setSource(QVideoSink* value) {
        if (from == value) return;
        QObject::disconnect(frameConnection);
        QObject::disconnect(sourceDestroyed);
        from = value;
        reset();
        if (from) {
            const QPointer<QVideoSink> watched = from;
            frameConnection = connect(from, &QVideoSink::videoFrameChanged, this,
                [this, watched](const QVideoFrame& frame) {
                    if (watched && watched == from) forward(frame);
                });
            sourceDestroyed = connect(from, &QObject::destroyed, this, [this] {
                from.clear();
                reset();
                emit sourceChanged();
            });
        }
        prime();
        emit sourceChanged();
    }

    void setSink(QVideoSink* value) {
        if (to == value) return;
        QObject::disconnect(sinkDestroyed);
        if (to && to != from) to->setVideoFrame({});
        to = value;
        if (to) sinkDestroyed = connect(to, &QObject::destroyed, this, [this] {
            to.clear();
            setReady(false);
            emit sinkChanged();
        });
        reset();
        prime();
        emit sinkChanged();
    }

    void setMaxFps(int value) {
        value = std::max(0, value);
        if (fps == value) return;
        fps = value;
        deadline = 0;
        emit maxFpsChanged();
    }

    void setPaused(bool value) {
        if (frozen == value) return;
        frozen = value;
        if (!frozen) {
            deadline = 0;
            prime();
        }
        emit pausedChanged();
    }

signals:
    void sourceChanged();
    void sinkChanged();
    void maxFpsChanged();
    void pausedChanged();
    void readyChanged();
    void frameForwarded();

private:
    void setReady(bool value) {
        if (valid == value) return;
        valid = value;
        emit readyChanged();
    }
    void reset() {
        deadline = 0;
        if (to && to != from) to->setVideoFrame({});
        setReady(false);
    }
    void prime() {
        if (from && to && from != to) forward(from->videoFrame());
    }
    void forward(const QVideoFrame& frame) {
        if (!from || !to || from == to) return;
        // A paused reader owns its last presented frame, not the decoder's
        // playback state. The first frame still primes a newly opened reader.
        if (frozen && valid) return;
        if (!frame.isValid()) { reset(); return; }
        const auto now = clock.nsecsElapsed();
        if (fps > 0) {
            const qint64 period = 1000000000LL / fps;
            // Keep a deadline rather than dropping every other frame on a
            // fractional source rate. Never queue a catch-up burst.
            if (valid && now < deadline) return;
            deadline = deadline == 0 || now - deadline >= period
                ? now + period : deadline + period;
        }
        to->setVideoFrame(frame);
        setReady(true);
        emit frameForwarded();
    }

    QPointer<QVideoSink> from, to;
    QMetaObject::Connection frameConnection, sourceDestroyed, sinkDestroyed;
    QElapsedTimer clock;
    qint64 deadline = 0;
    int fps = 0;
    bool valid = false;
    bool frozen = false;
};
