#pragma once
#include <stdint.h>
#include <stddef.h>

typedef struct KZDocument KZDocument;
typedef struct KZList KZList;
typedef struct KZNode KZNode;

KZDocument *kz_open(const void *bytes, size_t length);
void kz_close(KZDocument *doc);
int kz_valid(const char *expression);
KZList *kz_query(KZDocument *doc, KZNode *parent, const char *expression);
int kz_count(KZList *list);
KZNode *kz_at(KZList *list, int index);
void kz_release(KZList *list);
char *kz_read(KZNode *node, const char *attribute);
void kz_free(char *value);
