# B299: ML Kit text recognition plugin references the Devanagari
# script options class compileOnly; we do not bundle that script,
# so tell R8 the missing class is expected.
-dontwarn com.google.mlkit.vision.text.devanagari.**
