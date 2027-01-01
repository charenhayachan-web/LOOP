#include "LoopArchive.h"
#include <archive.h>
#include <archive_entry.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <limits.h>
#include <locale.h>
#ifdef __APPLE__
#include <xlocale.h>
#endif
static int safe_path(const char *name) {
    if (!name || !*name || name[0]=='/' || strchr(name, '\\') || strchr(name, ':')) return 0;
    const char *p=name;
    while (*p) {
        const char *q=strchr(p,'/');
        size_t len=q?(size_t)(q-p):strlen(p);
        if (!len || (len==1&&p[0]=='.') || (len==2&&p[0]=='.'&&p[1]=='.')) return 0;
        if (!q) break;
        p=q+1;
    }
    return 1;
}
static int directory(const char *path) {
    if (mkdir(path,0700)==0) return 0;
    struct stat st;
    return errno==EEXIST && lstat(path,&st)==0 && S_ISDIR(st.st_mode) ? 0 : -1;
}
static int32_t loop_extract_impl(const char *source,const char *destination,int64_t maxBytes,LoopProgress progress,void *context,char *error,int32_t cap) {
    struct archive *a=archive_read_new();
    struct archive_entry *e;
    int result=-1, status, count=0, fd=-1;
    int64_t total=0;
    char path[PATH_MAX];
    char buffer[131072];
    const char *message="解凍できませんでした";
    if (!a) { snprintf(error,cap,"%s",message); return -1; }
    archive_read_support_filter_none(a);
    archive_read_support_format_zip(a);
    archive_read_support_format_rar(a);
    archive_read_support_format_rar5(a);
    archive_read_support_format_7zip(a);
    if (archive_read_open_filename(a,source,131072)!=ARCHIVE_OK) goto archive_error;
    while ((status=archive_read_next_header(a,&e))==ARCHIVE_OK) {
        if (++count>100000) { message="ファイル数が多すぎます"; goto fail; }
        const char *name=archive_entry_pathname_utf8(e);
        if (!name) name=archive_entry_pathname(e);
        if (!safe_path(name) || archive_entry_symlink(e) || archive_entry_hardlink(e)) { message="安全でないファイルパスを検出しました"; goto fail; }
        if (archive_entry_is_encrypted(e)>0) { message="暗号化された圧縮ファイルは非対応です"; goto fail; }
        if (archive_entry_size(e)>maxBytes-total) { message="空き容量が不足しています"; goto fail; }
        if (snprintf(path,sizeof(path),"%s/%s",destination,name)>=(int)sizeof(path)) { message="パスが長すぎます"; goto fail; }
        size_t base=strlen(destination)+1;
        for (char *p=path+base; *p; ++p) {
            if (*p=='/') { *p=0; if(directory(path)){message="フォルダを作成できません";goto fail;} *p='/'; }
        }
        int type=archive_entry_filetype(e);
        if (type==AE_IFDIR) { if(directory(path)){message="フォルダを作成できません";goto fail;} continue; }
        if (type!=AE_IFREG) { message="特殊ファイルは非対応です"; goto fail; }
        fd=open(path,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0600);
        if (fd<0) { message="ファイルが重複しているか、保存できません"; goto fail; }
        la_ssize_t n;
        while ((n=archive_read_data(a,buffer,sizeof(buffer)))>0) {
            if (n>maxBytes-total) { message="空き容量が不足しています"; goto fail; }
            size_t off=0;
            while(off<(size_t)n) { ssize_t w=write(fd,buffer+off,(size_t)n-off); if(w<=0){message="書き込みに失敗しました";goto fail;} off+=(size_t)w; }
            total+=n;
            if(progress && progress(context,total,archive_filter_bytes(a,-1))) { message="取り込みをキャンセルしました";goto fail; }
        }
        if(n<0) goto archive_error;
        if(close(fd)) { fd=-1; message="書き込みに失敗しました";goto fail; }
        fd=-1;
        if(progress && progress(context,total,archive_filter_bytes(a,-1))) { message="取り込みをキャンセルしました";goto fail; }
    }
    if(status!=ARCHIVE_EOF) goto archive_error;
    result=0; goto cleanup;
archive_error:
    message=archive_error_string(a);
    if(!message) message="解凍エラー";
fail:
    snprintf(error,cap,"%s",message);
cleanup:
    if(fd>=0) close(fd);
    archive_read_free(a);
    return result;
}

/* libarchive converts entry names using the current C locale. Use UTF-8
   on this worker thread only, including header reading and cleanup. */
int32_t loop_extract(const char *source,const char *destination,int64_t maxBytes,LoopProgress progress,void *context,char *error,int32_t cap) {
    locale_t utf8 = newlocale(LC_CTYPE_MASK, "en_US.UTF-8", (locale_t)0);
    if (!utf8) utf8 = newlocale(LC_CTYPE_MASK, "UTF-8", (locale_t)0);
    if (!utf8) utf8 = newlocale(LC_CTYPE_MASK, "C.UTF-8", (locale_t)0);
    if (!utf8) {
        snprintf(error, cap, "%s", "UTF-8文字コードの初期化に失敗しました");
        return -1;
    }
    locale_t previous = uselocale(utf8);
    if (!previous) {
        freelocale(utf8);
        snprintf(error, cap, "%s", "UTF-8文字コードの設定に失敗しました");
        return -1;
    }
    int32_t result = loop_extract_impl(source,destination,maxBytes,progress,context,error,cap);
    uselocale(previous);
    freelocale(utf8);
    return result;
}
