#!/usr/bin/env python3
"""Sade / Cam kontrast ölçümü (TASARIM §1). Theme.swift ile aynı hex değerleri; değer değişirse burada da değiştir.
Çalıştır: python3 tools/kontrast.py  → "hata: 0" olmalı."""
def lin(c):
    c/=255; return c/12.92 if c<=0.03928 else ((c+0.055)/1.055)**2.4
def L(h): r,g,b=(h>>16)&255,(h>>8)&255,h&255; return .2126*lin(r)+.7152*lin(g)+.0722*lin(b)
def cr(a,b):
    x,y=sorted([L(a),L(b)],reverse=True); return (x+.05)/(y+.05)
def blend(fg,bg,a):
    out=0
    for s in (16,8,0):
        f=(fg>>s)&255; b=(bg>>s)&255; out|=round(f*a+b*(1-a))<<s
    return out
import colorsys
# K1 (21 Kas): soğuk aileler sıcak tonun açıklığını korur, renk özü/doygunluğu ailenin olur (Theme.swift `Aile`).
AILE={'antrasit':(222,0.06),'lacivert':(213,0.16),'zeytin':(88,0.12)}
def aile(h,renk):
    if renk not in AILE: return h
    hue,cap=AILE[renk]
    r,g,b=((h>>16)&255)/255,((h>>8)&255)/255,(h&255)/255
    _,l,s=colorsys.rgb_to_hls(r,g,b)
    r,g,b=colorsys.hls_to_rgb(hue/360,l,min(s,cap))
    return (round(r*255)<<16)|(round(g*255)<<8)|round(b*255)
def fam(pair,renk): return tuple(aile(x,renk) for x in pair)
TODAY=(0xE02F26,0xFF453A)
# Vurgu seti renge göre (Theme.swift `Vurgu`): (accent, hc, fill, soft), her biri (açık, koyu)
VURGU={'lacivert':((0x2C5182,0x7FA7DB),(0x1F3F68,0xA2C1E9),(0x5483C0,0x6F99D0),(0xD1DEEE,0x1A222C)),
       'zeytin':((0x526B2C,0xB5D387),(0x3B4F1F,0xCBE3A8),(0x93B65E,0xA8C877),(0xE2EBD4,0x252B1B)),
       'bordo':((0x802E39,0xD8828D),(0x66212B,0xE7A4AD),(0xBF5F6C,0xCD727E),(0xEDD2D6,0x2C1A1D)),
       'antrasit':((0x40556E,0x95ABC5),(0x304257,0xB3C4D8),(0x6E88A6,0x869EB9),(0xD8DFE7,0x1E2328)),
       'siyah':((0x2B2824,0xF2EDE4),(0x0F0E0C,0xFFFFFF),(0x3A3632,0xDCD5C9),(0xE6E0D6,0x2A2723))}
ONFILL={'siyah':(0xF2EDE4,0x0F0E0C)}
VARSAYILAN=((0x8A5524,0xE3AF77),(0x663C17,0xEFC79C),(0xC98A4B,0xD9A066),(0xF0E2CF,0x2E2418))
# (açık, koyu)
RENK={'kahve':(0xEADCCB,0x351101),'siyah':(0xF2EDE4,0x0F0E0C),'lacivert':(0xE3EAF0,0x0F1A2B),
      'zeytin':(0xE3E8DC,0x1B2214),'bordo':(0xF0E3DF,0x2A0C10),'antrasit':(0xE4E4E0,0x1E1F22)}
SHEET=(0xFBF9F5,0x181613); SUNK=(0xEAE4D9,0x211E1A)
INK=(0x0F0E0C,0xF2EDE4); INK2=(0x2B2824,0xDCD5C9); GRAPHITE=(0x66615A,0xA39C90); GRAPHITE_HC=(0x47433C,0xCFC8BC)
FAINT=(0x807970,0x7D776D); ACCENT=(0x8A5524,0xE3AF77); ACCENT_FILL=(0xC98A4B,0xD9A066); ON_ACCENT=(0x0F0E0C,0x0F0E0C)
ACCENT_SOFT=(0xF0E2CF,0x2E2418); RECORD=(0xA63D2A,0xE2826B); ON_RECORD=(0xFBF9F5,0x0F0E0C); ON_INK=(0xF2EDE4,0x0F0E0C)
NOTION={"gray":(0xF1F1EF,0x2A2A28),"brown":(0xF4EEEE,0x352721),"orange":(0xFBECDD,0x3A281C),"yellow":(0xFBF3DB,0x362C1E),
        "green":(0xEDF3EC,0x1E2D26),"blue":(0xE7F3F8,0x152C38),"purple":(0xF6F3F9,0x2D2435),"pink":(0xFAF1F5,0x38232D),"red":(0xFDEBEC,0x3A2422)}
bad=0; worst={}
def chk(name,v,lim):
    global bad
    k=name.split(' ')[0]; worst[k]=min(worst.get(k,99),v)
    if v<lim: bad+=1; print(f"FAIL {name} {v:.2f} < {lim}")
for m,md in ((0,'açık'),(1,'koyu')):
    for cam in (False,True):
        for r,t in RENK.items():
            g=t[m]
            SH,SU=fam(SHEET,r),fam(SUNK,r)
            INK_,INK2_,GR,GRH,FA=fam(INK,r),fam(INK2,r),fam(GRAPHITE,r),fam(GRAPHITE_HC,r),fam(FAINT,r)
            ACC,ACC_HC,ACC_FILL,ACC_SOFT=VURGU.get(r,VARSAYILAN)
            # Cam kartı: yaprak %90, zemine karışır
            sheet=blend(SH[m],g,.9) if cam else SH[m]
            sunk=blend(SU[m],sheet,1.0)
            tag=f"{'cam' if cam else 'sade'}/{r}/{md}"
            for bg,bn in ((g,'zemin'),(sheet,'kart'),(sunk,'çukur')):
                chk(f"ink {tag} {bn}",cr(INK_[m],bg),7)
                chk(f"ink2 {tag} {bn}",cr(INK2_[m],bg),7)
                chk(f"grafit {tag} {bn}",cr(GR[m],bg),4.5)
                chk(f"grafitYK {tag} {bn}",cr(GRH[m],bg),7)
                chk(f"soluk {tag} {bn}",cr(FA[m],bg),3)
                chk(f"vurgu {tag} {bn}",cr(ACC[m],bg),4.5)
                chk(f"vurguYK {tag} {bn}",cr(ACC_HC[m],bg),7)
            chk(f"vurgu {tag} yumuşak",cr(ACC[m],ACC_SOFT[m]),4.5)
            chk(f"ink {tag} yumuşak",cr(INK_[m],ACC_SOFT[m]),7)
            chk(f"vurguÜstü {tag}",cr(ONFILL.get(r,ON_ACCENT)[m],ACC_FILL[m]),4.5)
            chk(f"kayıt {tag} kart",cr(RECORD[m],sheet),4.5)
            # Bugün kırmızısı: rakam/başlık metni zeminde ve kartta (büyük yazı: 3:1)
            chk(f"bugün {tag} zemin",cr(TODAY[m],g),3)
    chk(f"vurguÜstü {md}",cr(ON_ACCENT[m],ACCENT_FILL[m]),4.5)
    chk(f"kayıtÜstü {md}",cr(ON_RECORD[m],RECORD[m]),4.5)
    chk(f"bugünÜstü {md}",cr(0xFFFFFF,TODAY[m]),3)
    chk(f"mürekkepÜstü {md}",cr(ON_INK[m],INK[m]),7)
    for n,t in NOTION.items():
        chk(f"notion {n} {md} ink",cr(INK[m],t[m]),7)
        chk(f"notion {n} {md} soluk",cr(FAINT[m],t[m]),3)
# Fotoğraf: perde en az .62 ve kenar renginde #C4BDB1 için 4.5:1 (Look.gerekenPerde); en kötü durum = beyaz fotoğraf, perde .90
P=0x0F0E0C
for a in (.62,.74,.90):
    bg=blend(P,0xFFFFFF,a)
    if a>=.74: chk(f"foto beyaz perde{a}",cr(0xC4BDB1,bg),4.5)
    chk(f"fotoInk beyaz perde{a}",cr(INK[1],bg),4.5)
for k,v in sorted(worst.items()): print(f"{k:14} en düşük {v:.2f}")
print("hata:",bad)
