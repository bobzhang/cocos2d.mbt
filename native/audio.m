// macOS audio backend for cocos2d.mbt: CoreAudio AudioQueue output with a
// thread-safe C-side stereo float mixer (resampling, pitch, equal-power pan,
// looping, master volume, pause/resume) and ExtAudioFile decoding (WAV, MP3,
// M4A/AAC, AIFF, CAF, FLAC) with app-bundle Resources fallback.

#if defined(__APPLE__)

#include <AudioToolbox/AudioToolbox.h>
#include <CoreFoundation/CoreFoundation.h>
#include <math.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#include <moonbit.h>

#define AUDIO_OUT_RATE 44100
#define AUDIO_OUT_CHANNELS 2
#define AUDIO_BUF_COUNT 3
#define AUDIO_BUF_FRAMES 512
#define AUDIO_MAX_SOUNDS 4096
#define AUDIO_MAX_VOICES 256
#define AUDIO_MAX_DECODE_SAMPLES (32 * 1024 * 1024) // 128 MB of float32 samples

typedef struct sound_buf_t {
  float *samples; // interleaved float32
  int32_t frames;
  int32_t channels;
  int32_t rate;
  int32_t refcount;
  struct sound_buf_t *next_free;
} sound_buf_t;

typedef struct {
  int32_t active;
  int32_t gen;
  sound_buf_t *buf;
  double pos;  // current position in source frames
  double step; // source frames per output frame
  float volume;
  float pan; // -1..1
  int32_t looping;
} voice_t;

static struct {
  pthread_mutex_t mu;
  int initialized;
  int queue_started;
  int queue_failed;
  AudioQueueRef queue;
  AudioQueueBufferRef bufs[AUDIO_BUF_COUNT];
  sound_buf_t *sounds[AUDIO_MAX_SOUNDS];
  sound_buf_t *free_list; // deferred frees so the AudioQueue callback never calls free()
  voice_t voices[AUDIO_MAX_VOICES];
  float master_volume;
  int paused;
} aud = {
    .mu = PTHREAD_MUTEX_INITIALIZER,
    .initialized = 0,
    .queue_started = 0,
    .queue_failed = 0,
    .queue = NULL,
    .free_list = NULL,
    .master_volume = 1.0f,
    .paused = 0,
};

static void sound_release_locked(sound_buf_t *b) {
  if (!b)
    return;
  b->refcount--;
  if (b->refcount <= 0) {
    b->next_free = aud.free_list;
    aud.free_list = b;
  }
}

static void drain_free_list_unlocked(void) {
  pthread_mutex_lock(&aud.mu);
  sound_buf_t *list = aud.free_list;
  aud.free_list = NULL;
  pthread_mutex_unlock(&aud.mu);
  while (list) {
    sound_buf_t *next = list->next_free;
    free(list->samples);
    free(list);
    list = next;
  }
}

static void mix_frames_locked(float *out, int32_t frames) {
  memset(out, 0, (size_t)frames * AUDIO_OUT_CHANNELS * sizeof(float));
  if (aud.paused)
    return;
  const float master = aud.master_volume;
  const double half_pi = M_PI * 0.5;

  for (int v = 0; v < AUDIO_MAX_VOICES; v++) {
    voice_t *vc = &aud.voices[v];
    if (!vc->active || !vc->buf)
      continue;
    sound_buf_t *b = vc->buf;
    if (b->frames <= 0 || b->channels <= 0) {
      vc->active = 0;
      sound_release_locked(b);
      vc->buf = NULL;
      continue;
    }
    const float gain = vc->volume * master;
    const int32_t nframes = b->frames;
    // When muted (master_volume == 0 or voice volume == 0), still advance and
    // expire voices on time so unmuting never blasts accumulated queued sounds.
    if (gain <= 0.0f) {
      vc->pos += vc->step * (double)frames;
      if (vc->pos >= (double)nframes) {
        if (vc->looping) {
          vc->pos = fmod(vc->pos, (double)nframes);
          if (vc->pos < 0.0)
            vc->pos += (double)nframes;
        } else {
          vc->active = 0;
          sound_release_locked(b);
          vc->buf = NULL;
        }
      }
      continue;
    }
    const float pan = vc->pan;
    const int32_t ch = b->channels;
    const float *src = b->samples;

    // Equal-power panning matching WebAudio StereoPannerNode.
    float pan_l = 1.0f, pan_r = 1.0f;
    if (ch == 1) {
      double x = ((double)pan + 1.0) * 0.5;
      pan_l = (float)cos(x * half_pi);
      pan_r = (float)sin(x * half_pi);
    } else {
      double x = (pan <= 0.0f) ? ((double)pan + 1.0) : (double)pan;
      pan_l = (float)cos(x * half_pi);
      pan_r = (float)sin(x * half_pi);
    }

    for (int32_t i = 0; i < frames; i++) {
      int32_t idx = (int32_t)vc->pos;
      if (idx >= nframes) {
        if (vc->looping) {
          vc->pos = fmod(vc->pos, (double)nframes);
          if (vc->pos < 0.0)
            vc->pos += (double)nframes;
          idx = (int32_t)vc->pos;
        } else {
          vc->active = 0;
          sound_release_locked(b);
          vc->buf = NULL;
          break;
        }
      }
      float frac = (float)(vc->pos - (double)idx);
      int32_t next = idx + 1;
      if (next >= nframes) {
        next = vc->looping ? 0 : (nframes - 1);
      }
      float out_l, out_r;
      if (ch == 1) {
        float s = src[idx] + (src[next] - src[idx]) * frac;
        out_l = s * pan_l;
        out_r = s * pan_r;
      } else {
        float sl = src[idx * ch] + (src[next * ch] - src[idx * ch]) * frac;
        float sr =
            src[idx * ch + 1] + (src[next * ch + 1] - src[idx * ch + 1]) * frac;
        if (pan <= 0.0f) {
          out_l = sl + sr * pan_l;
          out_r = sr * pan_r;
        } else {
          out_l = sl * pan_l;
          out_r = sr + sl * pan_r;
        }
      }
      out[i * 2] += out_l * gain;
      out[i * 2 + 1] += out_r * gain;

      vc->pos += vc->step;
      if (vc->pos >= (double)nframes) {
        if (vc->looping) {
          vc->pos = fmod(vc->pos, (double)nframes);
        } else {
          vc->active = 0;
          sound_release_locked(b);
          vc->buf = NULL;
          break;
        }
      }
    }
  }

  // Clamp mixed output to [-1, 1] to prevent hard wrap distortion.
  int32_t total = frames * AUDIO_OUT_CHANNELS;
  for (int32_t i = 0; i < total; i++) {
    float s = out[i];
    if (s > 1.0f)
      out[i] = 1.0f;
    else if (s < -1.0f)
      out[i] = -1.0f;
  }
}

static void audio_queue_cb(void *user_data, AudioQueueRef aq,
                           AudioQueueBufferRef buf) {
  (void)user_data;
  pthread_mutex_lock(&aud.mu);
  mix_frames_locked((float *)buf->mAudioData, AUDIO_BUF_FRAMES);
  pthread_mutex_unlock(&aud.mu);
  buf->mAudioDataByteSize =
      AUDIO_BUF_FRAMES * AUDIO_OUT_CHANNELS * (UInt32)sizeof(float);
  AudioQueueEnqueueBuffer(aq, buf, 0, NULL);
}

static void audio_shutdown(void) {
  pthread_mutex_lock(&aud.mu);
  AudioQueueRef q = aud.queue;
  aud.queue = NULL;
  aud.queue_started = 0;
  pthread_mutex_unlock(&aud.mu);
  if (q) {
    AudioQueueStop(q, true);
    AudioQueueDispose(q, true);
  }
}

static void ensure_queue_locked(void) {
  if (aud.queue_started || aud.queue_failed)
    return;
  AudioStreamBasicDescription fmt = {0};
  fmt.mSampleRate = AUDIO_OUT_RATE;
  fmt.mFormatID = kAudioFormatLinearPCM;
  fmt.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
  fmt.mBitsPerChannel = 32;
  fmt.mChannelsPerFrame = AUDIO_OUT_CHANNELS;
  fmt.mFramesPerPacket = 1;
  fmt.mBytesPerFrame = AUDIO_OUT_CHANNELS * sizeof(float);
  fmt.mBytesPerPacket = fmt.mBytesPerFrame;

  OSStatus st =
      AudioQueueNewOutput(&fmt, audio_queue_cb, NULL, NULL, NULL, 0, &aud.queue);
  if (st != noErr || !aud.queue) {
    aud.queue = NULL;
    aud.queue_failed = 1;
    return;
  }
  UInt32 bytes = AUDIO_BUF_FRAMES * AUDIO_OUT_CHANNELS * (UInt32)sizeof(float);
  for (int i = 0; i < AUDIO_BUF_COUNT; i++) {
    st = AudioQueueAllocateBuffer(aud.queue, bytes, &aud.bufs[i]);
    if (st != noErr) {
      AudioQueueDispose(aud.queue, true);
      aud.queue = NULL;
      aud.queue_failed = 1;
      return;
    }
    memset(aud.bufs[i]->mAudioData, 0, bytes);
    aud.bufs[i]->mAudioDataByteSize = bytes;
    AudioQueueEnqueueBuffer(aud.queue, aud.bufs[i], 0, NULL);
  }
  st = AudioQueueStart(aud.queue, NULL);
  if (st != noErr) {
    AudioQueueDispose(aud.queue, true);
    aud.queue = NULL;
    aud.queue_failed = 1;
    return;
  }
  aud.queue_started = 1;
  if (!aud.initialized) {
    aud.initialized = 1;
    atexit(audio_shutdown);
  }
}

// Resolve a relative path against CWD first, then the app bundle's Resources
// directory (matching native/stub.m).
static char *audio_resolve_path(const char *path) {
  struct stat st;
  if (path[0] == '/' || (stat(path, &st) == 0 && S_ISREG(st.st_mode))) {
    return strdup(path);
  }
  CFBundleRef bundle = CFBundleGetMainBundle();
  CFURLRef res = bundle ? CFBundleCopyResourcesDirectoryURL(bundle) : NULL;
  char dir[4096];
  if (res &&
      CFURLGetFileSystemRepresentation(res, true, (UInt8 *)dir, sizeof dir)) {
    CFRelease(res);
    size_t n = strlen(dir) + strlen(path) + 2;
    char *full = (char *)malloc(n);
    if (full)
      snprintf(full, n, "%s/%s", dir, path);
    return full;
  }
  if (res)
    CFRelease(res);
  return strdup(path);
}

static void store_sound_locked(int32_t slot, sound_buf_t *buf) {
  if (slot < 0 || slot >= AUDIO_MAX_SOUNDS) {
    sound_release_locked(buf);
    return;
  }
  if (aud.sounds[slot]) {
    sound_release_locked(aud.sounds[slot]);
  }
  aud.sounds[slot] = buf;
}

MOONBIT_FFI_EXPORT int32_t cc_audio_create_sound(int32_t slot, float *samples,
                                                 int32_t rate,
                                                 int32_t channels) {
  if (slot < 0 || slot >= AUDIO_MAX_SOUNDS || rate <= 0 || channels <= 0)
    return 0;
  int32_t total = Moonbit_array_length(samples);
  int32_t frames = total / channels;
  if (frames <= 0)
    return 0;
  int32_t out_ch = channels >= 2 ? 2 : 1;
  size_t out_samples = (size_t)frames * (size_t)out_ch;
  float *copy = (float *)malloc(out_samples * sizeof(float));
  if (!copy)
    return 0;
  if (channels == out_ch) {
    memcpy(copy, samples, out_samples * sizeof(float));
  } else {
    // Downmix >2 channels to stereo by taking first two channels.
    for (int32_t f = 0; f < frames; f++) {
      copy[f * 2] = samples[f * channels];
      copy[f * 2 + 1] = samples[f * channels + 1];
    }
  }
  sound_buf_t *b = (sound_buf_t *)malloc(sizeof(sound_buf_t));
  if (!b) {
    free(copy);
    return 0;
  }
  b->samples = copy;
  b->frames = frames;
  b->channels = out_ch;
  b->rate = rate;
  b->refcount = 1;
  b->next_free = NULL;

  pthread_mutex_lock(&aud.mu);
  store_sound_locked(slot, b);
  pthread_mutex_unlock(&aud.mu);
  drain_free_list_unlocked();
  return 1;
}

MOONBIT_FFI_EXPORT int32_t cc_audio_load_file(int32_t slot,
                                              moonbit_bytes_t path,
                                              int32_t *out_info) {
  out_info[0] = out_info[1] = out_info[2] = 0;
  if (slot < 0 || slot >= AUDIO_MAX_SOUNDS)
    return 0;
  char *resolved = audio_resolve_path((const char *)path);
  if (!resolved)
    return 0;
  CFStringRef cfpath =
      CFStringCreateWithCString(NULL, resolved, kCFStringEncodingUTF8);
  free(resolved);
  if (!cfpath)
    return 0;
  CFURLRef url =
      CFURLCreateWithFileSystemPath(NULL, cfpath, kCFURLPOSIXPathStyle, false);
  CFRelease(cfpath);
  if (!url)
    return 0;

  ExtAudioFileRef ef = NULL;
  OSStatus st = ExtAudioFileOpenURL(url, &ef);
  CFRelease(url);
  if (st != noErr || !ef)
    return 0;

  AudioStreamBasicDescription file_fmt = {0};
  UInt32 prop_size = sizeof(file_fmt);
  st = ExtAudioFileGetProperty(ef, kExtAudioFileProperty_FileDataFormat,
                               &prop_size, &file_fmt);
  if (st != noErr || file_fmt.mSampleRate <= 0 ||
      file_fmt.mChannelsPerFrame == 0) {
    ExtAudioFileDispose(ef);
    return 0;
  }

  int32_t rate = (int32_t)llround(file_fmt.mSampleRate);
  int32_t out_ch = file_fmt.mChannelsPerFrame >= 2 ? 2 : 1;

  AudioStreamBasicDescription client_fmt = {0};
  client_fmt.mSampleRate = (Float64)rate;
  client_fmt.mFormatID = kAudioFormatLinearPCM;
  client_fmt.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
  client_fmt.mBitsPerChannel = 32;
  client_fmt.mChannelsPerFrame = (UInt32)out_ch;
  client_fmt.mFramesPerPacket = 1;
  client_fmt.mBytesPerFrame = (UInt32)(out_ch * sizeof(float));
  client_fmt.mBytesPerPacket = client_fmt.mBytesPerFrame;

  st = ExtAudioFileSetProperty(ef, kExtAudioFileProperty_ClientDataFormat,
                               sizeof(client_fmt), &client_fmt);
  if (st != noErr) {
    ExtAudioFileDispose(ef);
    return 0;
  }

  SInt64 est_frames = 0;
  prop_size = sizeof(est_frames);
  ExtAudioFileGetProperty(ef, kExtAudioFileProperty_FileLengthFrames,
                          &prop_size, &est_frames);
  size_t cap_frames = (est_frames > 0 && est_frames < AUDIO_MAX_DECODE_SAMPLES)
                          ? (size_t)est_frames + 1024
                          : 16384;
  float *pcm = (float *)malloc(cap_frames * (size_t)out_ch * sizeof(float));
  if (!pcm) {
    ExtAudioFileDispose(ef);
    return 0;
  }

  size_t total_frames = 0;
  const UInt32 chunk_frames = 4096;
  float *tmp = (float *)malloc(chunk_frames * (size_t)out_ch * sizeof(float));
  if (!tmp) {
    free(pcm);
    ExtAudioFileDispose(ef);
    return 0;
  }

  int ok = 1;
  for (;;) {
    UInt32 n = chunk_frames;
    AudioBufferList abl;
    abl.mNumberBuffers = 1;
    abl.mBuffers[0].mNumberChannels = (UInt32)out_ch;
    abl.mBuffers[0].mDataByteSize = n * (UInt32)out_ch * (UInt32)sizeof(float);
    abl.mBuffers[0].mData = tmp;
    st = ExtAudioFileRead(ef, &n, &abl);
    if (st != noErr) {
      ok = 0;
      break;
    }
    if (n == 0)
      break;
    if ((total_frames + n) * (size_t)out_ch > AUDIO_MAX_DECODE_SAMPLES) {
      ok = 0;
      break;
    }
    if (total_frames + n > cap_frames) {
      size_t new_cap = cap_frames * 2;
      if (new_cap < total_frames + n)
        new_cap = total_frames + n;
      float *grown =
          (float *)realloc(pcm, new_cap * (size_t)out_ch * sizeof(float));
      if (!grown) {
        ok = 0;
        break;
      }
      pcm = grown;
      cap_frames = new_cap;
    }
    memcpy(pcm + total_frames * (size_t)out_ch, tmp,
           (size_t)n * (size_t)out_ch * sizeof(float));
    total_frames += n;
  }

  free(tmp);
  ExtAudioFileDispose(ef);
  if (!ok || total_frames == 0) {
    free(pcm);
    return 0;
  }

  sound_buf_t *b = (sound_buf_t *)malloc(sizeof(sound_buf_t));
  if (!b) {
    free(pcm);
    return 0;
  }
  b->samples = pcm;
  b->frames = (int32_t)total_frames;
  b->channels = out_ch;
  b->rate = rate;
  b->refcount = 1;
  b->next_free = NULL;

  pthread_mutex_lock(&aud.mu);
  store_sound_locked(slot, b);
  pthread_mutex_unlock(&aud.mu);
  drain_free_list_unlocked();

  out_info[0] = rate;
  out_info[1] = out_ch;
  out_info[2] = (int32_t)total_frames;
  return 1;
}

MOONBIT_FFI_EXPORT void cc_audio_destroy_sound(int32_t slot) {
  if (slot < 0 || slot >= AUDIO_MAX_SOUNDS)
    return;
  pthread_mutex_lock(&aud.mu);
  if (aud.sounds[slot]) {
    sound_release_locked(aud.sounds[slot]);
    aud.sounds[slot] = NULL;
  }
  pthread_mutex_unlock(&aud.mu);
  drain_free_list_unlocked();
}

MOONBIT_FFI_EXPORT int32_t cc_audio_play(int32_t sound_slot, int32_t voice_slot,
                                         int32_t voice_gen, double volume,
                                         double pitch, double pan,
                                         int32_t looping) {
  if (sound_slot < 0 || sound_slot >= AUDIO_MAX_SOUNDS || voice_slot < 0 ||
      voice_slot >= AUDIO_MAX_VOICES)
    return 0;
  if (!isfinite(volume) || volume < 0.0)
    volume = 0.0;
  if (!isfinite(pitch) || pitch <= 0.0)
    pitch = 1.0;
  else if (pitch < 0.0625)
    pitch = 0.0625;
  else if (pitch > 16.0)
    pitch = 16.0;
  if (!isfinite(pan))
    pan = 0.0;
  else if (pan < -1.0)
    pan = -1.0;
  else if (pan > 1.0)
    pan = 1.0;
  pthread_mutex_lock(&aud.mu);
  sound_buf_t *b = aud.sounds[sound_slot];
  if (!b || b->frames <= 0) {
    pthread_mutex_unlock(&aud.mu);
    return 0;
  }
  ensure_queue_locked();
  if (aud.queue_failed || !aud.queue_started) {
    pthread_mutex_unlock(&aud.mu);
    drain_free_list_unlocked();
    return 0;
  }
  voice_t *vc = &aud.voices[voice_slot];
  if (vc->active && vc->buf) {
    sound_release_locked(vc->buf);
  }
  b->refcount++;
  vc->active = 1;
  vc->gen = voice_gen;
  vc->buf = b;
  vc->pos = 0.0;
  vc->step = ((double)b->rate / (double)AUDIO_OUT_RATE) * pitch;
  if (!isfinite(vc->step) || vc->step <= 0.0)
    vc->step = 1.0;
  vc->volume = (float)volume;
  vc->pan = (float)pan;
  vc->looping = looping ? 1 : 0;
  pthread_mutex_unlock(&aud.mu);
  drain_free_list_unlocked();
  return 1;
}

MOONBIT_FFI_EXPORT int32_t cc_audio_voice_alive(int32_t voice_slot,
                                                int32_t voice_gen) {
  if (voice_slot < 0 || voice_slot >= AUDIO_MAX_VOICES)
    return 0;
  pthread_mutex_lock(&aud.mu);
  int32_t alive =
      aud.voices[voice_slot].active && aud.voices[voice_slot].gen == voice_gen;
  pthread_mutex_unlock(&aud.mu);
  return alive;
}

MOONBIT_FFI_EXPORT void cc_audio_stop(int32_t voice_slot, int32_t voice_gen) {
  if (voice_slot < 0 || voice_slot >= AUDIO_MAX_VOICES)
    return;
  pthread_mutex_lock(&aud.mu);
  voice_t *vc = &aud.voices[voice_slot];
  if (vc->active && vc->gen == voice_gen) {
    vc->active = 0;
    sound_release_locked(vc->buf);
    vc->buf = NULL;
  }
  pthread_mutex_unlock(&aud.mu);
  drain_free_list_unlocked();
}

MOONBIT_FFI_EXPORT void cc_audio_set_volume(int32_t voice_slot,
                                            int32_t voice_gen, double volume) {
  if (voice_slot < 0 || voice_slot >= AUDIO_MAX_VOICES)
    return;
  if (!isfinite(volume) || volume < 0.0)
    volume = 0.0;
  pthread_mutex_lock(&aud.mu);
  voice_t *vc = &aud.voices[voice_slot];
  if (vc->active && vc->gen == voice_gen) {
    vc->volume = (float)volume;
  }
  pthread_mutex_unlock(&aud.mu);
}

MOONBIT_FFI_EXPORT void cc_audio_stop_all(void) {
  pthread_mutex_lock(&aud.mu);
  for (int i = 0; i < AUDIO_MAX_VOICES; i++) {
    if (aud.voices[i].active) {
      aud.voices[i].active = 0;
      sound_release_locked(aud.voices[i].buf);
      aud.voices[i].buf = NULL;
    }
  }
  pthread_mutex_unlock(&aud.mu);
  drain_free_list_unlocked();
}

MOONBIT_FFI_EXPORT void cc_audio_set_master_volume(double volume) {
  if (!isfinite(volume) || volume < 0.0)
    volume = 0.0;
  pthread_mutex_lock(&aud.mu);
  aud.master_volume = (float)volume;
  pthread_mutex_unlock(&aud.mu);
}

MOONBIT_FFI_EXPORT void cc_audio_set_paused(int32_t paused) {
  pthread_mutex_lock(&aud.mu);
  aud.paused = paused ? 1 : 0;
  pthread_mutex_unlock(&aud.mu);
}

#endif // __APPLE__
