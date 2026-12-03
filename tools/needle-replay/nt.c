#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "needle.h"
/* usage: nt model.cact wav [lang|-] [keywordsfile|-] [startsec endsec]... ; prints JSON per segment */
static double now(){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec+t.tv_nsec/1e9;}
int main(int c,char**v){
  FILE*f=fopen(v[1],"rb");fseek(f,0,SEEK_END);long n=ftell(f);fseek(f,0,SEEK_SET);unsigned char*m=malloc(n);fread(m,1,n,f);fclose(f);
  if(needle_load(m,n)<0){fprintf(stderr,"load: %s\n",needle_last_error());return 1;}
  f=fopen(v[2],"rb");fseek(f,0,SEEK_END);long w=ftell(f)-44;fseek(f,44,SEEK_SET);float*p=malloc(w);fread(p,1,w,f);fclose(f);int ns=w/4;
  const char*lang=(c>3&&strcmp(v[3],"-"))?v[3]:NULL;char*kw=NULL;
  if(c>4&&strcmp(v[4],"-")){FILE*k=fopen(v[4],"rb");fseek(k,0,SEEK_END);long kn=ftell(k);fseek(k,0,SEEK_SET);kw=calloc(kn+1,1);fread(kw,1,kn,k);fclose(k);}
  static char out[1<<17];
  if(c<=5){double t=now();int r=needle_transcribe(p,ns,lang,kw,0,out,sizeof out);printf("%s\n[%d tok, %.2fs wall, audio %.1fs]\n",r<0?needle_last_error():out,r,now()-t,ns/16000.0);return 0;}
  for(int i=5;i+1<c;i+=2){int a=atof(v[i])*16000,b=atof(v[i+1])*16000;if(b>ns)b=ns;double t=now();int r=needle_transcribe(p+a,b-a,lang,kw,0,out,sizeof out);printf("%s\n[%.1f-%.1f %.2fs wall]\n",r<0?needle_last_error():out,a/16000.0,b/16000.0,now()-t);}
  return 0;}
