# HacPasaport — Taşınabilir Kurulum ve Dağıtım Paketi

Diyanet İşleri Başkanlığı **HacPasaport** (`swingUI.jar`) uygulamasını, `/opt` dizinine veya çalışma zamanı `sudo` yetkisine ihtiyaç duymadan doğrudan kullanıcının ev dizinine (`$HOME/HacPasaport`) gömülü **Java 8u241 (`jre241`)** ile kuran taşınabilir kurulum, paketleme ve çalıştırma altyapısı.

> **Desteklenen Sistemler:** Pardus 25 / Debian 13 (`yirmibes` / `trixie`) ve Pardus 23 / Debian 12 (`bookworm`), **64-bit (`amd64`)**.

---

## İçindekiler

1. [Proje Dizin Yapısı](#proje-dizin-yapısı)
2. [Özellikler](#özellikler)
3. [Kurulum ve Kullanım](#kurulum-ve-kullanım)
4. [Komut Satırı Parametreleri](#komut-satırı-parametreleri)
5. [Ortam Değişkenleri](#ortam-değişkenleri)
6. [Geliştirici / Paketleme Akışı](#geliştirici--paketleme-akışı)
7. [Sorun Giderme](#sorun-giderme)

---

## Proje Dizin Yapısı

```text
hacpasaport-bulut/
├── hacpasaport-bulut.sh        # Ana kurulum ve yönetim betiği
├── paketle.sh                  # HacPasaport/ dizininden dağıtım ZIP + SHA256 üretir
├── HacPasaport.zip             # Dağıtıma hazır sıkıştırılmış uygulama paketi
├── HacPasaport.zip.sha256      # HacPasaport.zip SHA256 doğrulama dosyası
├── README.md                   # Proje dokümantasyonu
└── HacPasaport/                # Ev dizinine açılan taşınabilir uygulama paketi
    ├── pasaport.sh             # Uygulama başlatıcı (JNA/PC-SC/SSL kontrolleri + Java 8u241)
    ├── swingUI.jar             # HacPasaport Swing uygulaması (taşınabilir yama uygulanmış)
    ├── opencv-3.4.2-0.jar      # OpenCV 3.4.2 (execstack bayrağı temizlenmiş)
    ├── jre241/                 # Gömülü Java 8u241 çalışma zamanı
    ├── cacerts                 # GlobalSign ara sertifikalı önceden üretilmiş truststore
    ├── certs/                  # GlobalSign RSA OV SSL CA 2018 ara sertifikası (.pem)
    ├── tessdata/               # Tesseract OCR dil verileri (eng, osd)
    ├── icon/canon-lide-210.png # Masaüstü ve menü kısayol ikonu
    ├── Ayar.txt                # OCR eşik (threshold) ayarı
    ├── sc.sh                   # scanimage tarama komutu betiği
    ├── sertifika.py            # cacerts truststore oluşturucu
    ├── patch_opencv.py         # OpenCV .so execstack temizleme yaması
    └── patch_swingui.py        # swingUI.jar içindeki /opt ve sudo yollarını yamalar
```

---

## Özellikler

### 1. Donanım Kontrolü (`lsusb`)
- Kurulum başında sistemde **Canon CanoScan LiDE** serisi (ör. LiDE 100/110/120/200/210/220/300/400 — USB Vendor ID `04a9`) pasaport tarayıcı cihazı aranır.
- Cihaz algılanmazsa kurulum durdurulur ve aşağıdaki bilgilendirme gösterilir:
  - `Sistemde pasaport okuyucu cihaz algılanmadı`
  - `Pasaport okuyucu cihaz yoksa kuruluma gerek yok`
- Test ortamları için `--no-hardware` / `--test` parametresi ile bu kontrol atlanabilir.

### 2. Çoklu Kaynaktan Otomatik İndirme ve Doğrulama
- Geçerli bir yerel önbellek (`$HOME/HacPasaport_Kurulum.zip`) yoksa sırayla aşağıdaki adreslerden indirir; biri başarısız olursa otomatik olarak sonraki kaynağa geçer:
  1. **Diyanet Bulut** (`bulut.diyanet.gov.tr`)
  2. **GitHub Releases** (`github.com`)
  3. **Google Drive** (`drive.usercontent.google.com` büyük dosya onay parametresiyle)
- **Gömülü terminal uyumlu ilerleme göstergesi:** `\r` veya ANSI kaçış kodları kullanmadan, saf ASCII (`:` ve `.`) ile 12 satırda (`8%`–`100%`) yatay dolum ve satır başına `serkanoyanik` harflerini gösterir.
- İndirilen veya yerel verilen ZIP dosyası `unzip -tq` (ve `EXPECTED_SHA256` tanımlıysa SHA256) ile doğrulanır.

### 3. Kurumsal Mağaza (Market) ve Manuel Sistem Paketi Yönetimi
- Uygulamanın çalışması için gereken sistem paketleri kontrol edilir:
  `sane-utils`, `libsane1`, `tesseract-ocr`, `tesseract-ocr-eng`, `pcscd`, `libpcsclite1`, `libccid`, `libacsccid1`, `usbutils`, `curl`, `unzip`
- **Varsayılan davranış:**
  - Kurumsal Mağaza (`/etc/sudoers.d` ile parolasız `sudo`) veya `root` / `pkexec` altında çalıştırıldığında eksik paketleri parola sormadan `apt-get` ile kurar ve `pcscd` servisini etkinleştirip yeniden başlatır.
  - Normal kullanıcı manuel olarak parametresiz çalıştırmış ve parolasız `sudo` yetkisi yoksa parola sorup terminali bekletmez; uyarı verip kurulum komutunu gösterir.
  - Mağaza dışı manuel kurulumlarda `--system-install` parametresi etkileşimli `sudo` ile eksik paketleri kurmaya devam eder.
- `sudo` veya `root` ile çalıştırılsa dahi kurulum `/root` dizinine yapılmaz; `$SUDO_USER`, `PKEXEC_UID` veya `--user` ile belirlenen kullanıcının ev dizinine (`$TARGET_HOME/HacPasaport`) açılır ve dosya/kısayol sahiplikleri (`chown`) hedef kullanıcıya atanır.

### 4. Eski `/opt/HacPasaport` Kurulumu Tespiti
- Sistemde eski kurulumdan kalan `/opt/HacPasaport` dizini veya `/usr/share/applications/*.desktop` içinde `/opt/HacPasaport` referansı varsa otomatik silmez; çakışma olmaması için kurulum başında ve sonunda kaldırma komutlarını (`sudo rm -rf /opt/HacPasaport` vb.) hatırlatır.

### 5. Taşınabilir Çalışma Zamanı (`pasaport.sh`)
- **`sudo` gerektirmez:** Gömülü Java `1.8.0_241` (`jre241`), önceden hazırlanmış GlobalSign ara sertifikalı `cacerts` ve `swingUI.jar` içindeki `./Ayar.txt` + `/bin/echo` yamalarıyla tamamen kullanıcı ev dizininde çalışır.
- **OpenCV uyumluluğu:** Pardus 25 / Debian 13 (`glibc >= 2.41`) için `opencv-3.4.2-0.jar` içindeki `execstack` bayrağı temizlenmiştir; ek güvence olarak `GLIBC_TUNABLES` ayarlanır.
- **Kullanıcı alanında JNA & PC/SC bağları:** Açılışta sistemdeki `libtesseract.so*` ve `libleptonica.so*` / `liblept.so*` kütüphanelerini `$SCRIPT_DIR/lib` altına sembolik bağ ile bağlayıp `-Djna.library.path` üzerinden yükler; `libpcsclite.so.1` yolunu `-Dsun.security.smartcardio.library` ile Java `SunPCSC` sağlayıcısına aktarır.
- **Ön kontroller ve uyarılar:** Açılışta FortiGate / Captive Portal / SSL denetimi, eksik `libtesseract` veya eksik `ACR128U` (`libacsccid1`) sürücüsü tespit edilirse `zenity` penceresi (ve terminal `stderr`) üzerinden kullanıcıyı uyarır.

---

## Kurulum ve Kullanım

### Ön Koşul (İzin)
```bash
chmod +x hacpasaport-bulut.sh
```

### 1. Standart / Kurumsal Mağaza Kurulumu
Canon Tarayıcı takılıyken buluttan indirir, gerekiyorsa (root veya parolasız `sudo` varsa) eksik sistem paketlerini kurar ve `$HOME/HacPasaport` altına kurulumu tamamlar:
```bash
./hacpasaport-bulut.sh
```

### 2. Manuel Sistemlerde Eksik Paketlerle Kurulum
Parolasız `sudo` yetkisi olmayan makinelerde etkileşimli `sudo` parolası isteyerek eksik paketleri de kurmak için:
```bash
./hacpasaport-bulut.sh --system-install
```

`root` kabuğundan belirli bir kullanıcı için kurmak isterseniz:
```bash
sudo ./hacpasaport-bulut.sh --user pardus
```

### 3. Test Ortamı (Tarayıcı Donanımı Olmadan / Yerel ZIP ile)
```bash
# Donanım kontrolünü atlayarak buluttan indirip kur
./hacpasaport-bulut.sh --no-hardware

# Yerel bir ZIP dosyası ile çevrimdışı test/kurulum
./hacpasaport-bulut.sh --no-hardware --local-zip ./HacPasaport.zip

# Sadece belirli bir kaynaktan indirerek test et (mevcut önbelleği yok say)
./hacpasaport-bulut.sh --no-hardware --force --source diyanet
./hacpasaport-bulut.sh --no-hardware --force --source github
./hacpasaport-bulut.sh --no-hardware --force --source gdrive
```

### 4. Uygulamayı Başlatma
Kurulum tamamlandığında:
- Uygulama menüsünde (**Pasaport Tarayıcı**) ve Masaüstü dizininde kısayol oluşturulur.
- Terminalden doğrudan başlatmak için:
  ```bash
  ~/HacPasaport/pasaport.sh
  ```

### 5. Kaldırma (`--uninstall`)
Kullanıcının ev dizinindeki kurulumu (`$HOME/HacPasaport`), indirme önbelleğini (`$HOME/HacPasaport_Kurulum.zip`) ve oluşturulan `.desktop` kısayollarını kaldırır (sistem paketlerine dokunmaz):
```bash
./hacpasaport-bulut.sh --uninstall
```

---

## Komut Satırı Parametreleri

| Parametre | Açıklama |
|---|---|
| `--no-hardware`, `--test` | Canon LiDE USB donanım kontrolünü atlar (test ortamları için). |
| `--local-zip <dosya.zip>` | İndirme yapmadan belirtilen yerel ZIP dosyası üzerinden kurulum yapar. |
| `--source <kaynak>` | Yalnızca belirtilen kaynağı dener: `diyanet`, `github` veya `gdrive`. |
| `--url <URL>` | Doğrudan belirtilen özel URL üzerinden indirir (Google Drive paylaşım linklerini otomatik dönüştürür). |
| `--system-install` | Eksik sistem paketlerini etkileşimli `sudo apt-get` ile kurar (`root` veya parolasız `sudo` varsa zaten varsayılandır). |
| `--no-system-install` | Eksik sistem paketlerini kurmaz; yalnızca eksik listesini uyarı olarak gösterir. |
| `--user <kullanıcı>` | Kurulumun yapılacağı hedef kullanıcıyı açıkça belirtir (`sudo`/`root` çalıştırmalarında önerilir). |
| `--force` | Önbellekteki `HacPasaport_Kurulum.zip` dosyasını ve mevcut kurulumu yeniler. |
| `--uninstall` | Hedef kullanıcının `HacPasaport` kurulumunu, önbellek ZIP'ini ve `.desktop` kısayollarını siler. |
| `-h`, `--help` | Yardım metnini gösterir ve çıkar. |

---

## Ortam Değişkenleri

### `hacpasaport-bulut.sh` için
| Değişken | Varsayılan | Açıklama |
|---|---|---|
| `HACPASAPORT_PORTAL_CHECK_URL` | `http://connectivitycheck.gstatic.com/generate_204` | Captive portal / FortiGate ön kontrol adresi. |
| `HACPASAPORT_LEGACY_OPT_DIR` | `/opt/HacPasaport` | Eski kurulum kontrolü için dizin yolu. |
| `HACPASAPORT_LEGACY_APPS_DIR` | `/usr/share/applications` | Eski sistem kısayollarının taranacağı dizin. |

### `HacPasaport/pasaport.sh` için
| Değişken | Varsayılan | Açıklama |
|---|---|---|
| `HACPASAPORT_JAVA_HOME` | `<uygulama_dizini>/jre241` | Kullanılacak Java 8u241 dizini. |
| `HACPASAPORT_SKIP_NETCHECK` | `0` | `1` yapılırsa açılıştaki FortiGate / SSL ağ kontrolünü atlar. |
| `HACPASAPORT_CHECK_HTTP_URL` | `http://www.hac.gov.tr/` | Açılış HTTP captive portal kontrol adresi. |
| `HACPASAPORT_CHECK_HTTPS_URL` | `https://www.hac.gov.tr/` | Açılış HTTPS / SSL kontrol adresi. |
| `GLIBC_TUNABLES` | `glibc.rtld.execstack=2` | Eski glibc/OpenCV execstack uyumluluk yedeği. |

---

## Geliştirici / Paketleme Akışı

`HacPasaport/` dizininde bir değişiklik yaptığınızda yeni dağıtım paketi oluşturmak için:

```bash
# (Gerekiyorsa) yamaları ve truststore'u yeniden doğrula:
python3 HacPasaport/patch_opencv.py HacPasaport/opencv-3.4.2-0.jar
python3 HacPasaport/patch_swingui.py HacPasaport/swingUI.jar
python3 HacPasaport/sertifika.py HacPasaport/jre241

# Dağıtım arşivini ve SHA256 dosyasını oluştur:
./paketle.sh
```

[paketle.sh](file:///home/user-dir/paketle.sh), sembolik bağları (`zip -r -y`) koruyarak kök dizinde çift klasör oluşturmadan `HacPasaport.zip` ve `HacPasaport.zip.sha256` çıktılarını üretir ve bütünlük testini (`unzip -tq`) yapar.

---

## Sorun Giderme

| Belirti | Olası Neden | Çözüm |
|---|---|---|
| Giriş ekranında **"Servise Bağlanamadı"** | FortiGate / Captive Portal oturumu açılmamış veya kurumsal proxy SSL sertifikası araya giriyor. | Tarayıcıdan ağ kimlik doğrulamasını tamamlayın; kurumsal SSL denetimi varsa kurum kök sertifikasını sisteme ekleyin (`/usr/local/share/ca-certificates/` + `update-ca-certificates`). |
| Tarama sonrası **Durum 5** (`libtesseract.so` bulunamadı) | `tesseract-ocr` / `libtesseract5` paketi eksik. | `./hacpasaport-bulut.sh --system-install` veya `sudo apt-get install -y tesseract-ocr tesseract-ocr-eng` çalıştırın. |
| Tarama ve MRZ sonrası **Durum 3**'te bekleme | Pasaport çip okuyucuya (`ACR128U`) yerleştirilmemiş veya `libacsccid1` / `pcscd` eksik. | `sudo apt-get install -y pcscd libpcsclite1 libccid libacsccid1 && sudo systemctl restart pcscd` sonrası `pcsc_scan` ile okuyucuyu doğrulayın. |
| Masaüstünde eski uygulama açılıyor | Önceki `/opt/HacPasaport` kurulumundan kalan kısayollar duruyor. | `sudo rm -rf /opt/HacPasaport` ve uyarıda listelenen `/usr/share/applications/*.desktop` dosyalarını kaldırın. |
