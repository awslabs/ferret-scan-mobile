### Security

- **A crafted picture can no longer hang a scan or end it by exhausting memory.** Engine
  v2.8.0 checks the structure of a picture's Exif block before decoding it
  ([ferret-scan#1163](https://github.com/awslabs/ferret-scan/issues/1163)). Measured
  through the app's Go facade: with v2.7.0 a 34-byte JPEG whose two Exif directories point
  at each other had not answered after 20 seconds, and a 48-byte JPEG that declares more
  values than it holds asked for one 12 GB block and stopped the process with "out of
  memory". With v2.8.0 both answer in 0.02 seconds and the file is listed as not fully
  examined, with the reason.
