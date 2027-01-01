# Only reading, joining and sound conversion. No network, no GPL parts.
PARTS=(--enable-static --disable-shared --enable-pic --disable-programs --disable-doc --disable-autodetect --disable-network --disable-avdevice --disable-avfilter --disable-swscale --disable-everything
  --enable-libmp3lame --enable-protocol=file
  --enable-demuxer=mov,matroska,mpegts,aac,mp3,ogg,flv,wav,flac
  --enable-muxer=mp4,ipod,matroska,mp3
  --enable-decoder=aac,aac_latm,opus,vorbis,mp3float,mp3,flac,alac,ac3,eac3,pcm_s16le,h264,hevc
  --enable-encoder=aac,libmp3lame
  --enable-parser=aac,aac_latm,h264,hevc,opus,vorbis,mpegaudio,vp8,vp9,av1,ac3,flac
  --enable-bsf=aac_adtstoasc,extract_extradata,h264_mp4toannexb,hevc_mp4toannexb,vp9_superframe,vp9_superframe_split,av1_frame_merge,opus_metadata)
