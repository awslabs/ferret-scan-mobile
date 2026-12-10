### Security

- **A crafted picture can no longer hang a scan.** Engine v2.8.0 checks the structure of a
  picture's Exif block before decoding it
  ([ferret-scan#1163](https://github.com/awslabs/ferret-scan/issues/1163)). Measured
  through the app's Go facade: with v2.7.0 a 34-byte JPEG whose two Exif directories name
  each other had not answered after 20 seconds. A 48-byte JPEG that declares more values
  than it holds made v2.7.0 ask for one 12 GB block: under a 3 GB memory limit that ended
  the process with "out of memory", and under a 20 GB limit the picture came back as fully
  examined. With v2.8.0 both pictures answer at once and are listed as not fully examined,
  with the reason.
