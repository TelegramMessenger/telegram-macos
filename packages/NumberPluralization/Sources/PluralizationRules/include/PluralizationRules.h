#pragma once

#include <stdint.h>

typedef enum __attribute__((enum_extensibility(open))) NumberPluralizationForm : int32_t {
    NumberPluralizationFormZero,
    NumberPluralizationFormOne,
    NumberPluralizationFormTwo,
    NumberPluralizationFormFew,
    NumberPluralizationFormMany,
    NumberPluralizationFormOther
} NumberPluralizationForm;

NumberPluralizationForm numberPluralizationForm(unsigned int lc, int n);
unsigned int pluralizationLanguageHash(const char *code);
