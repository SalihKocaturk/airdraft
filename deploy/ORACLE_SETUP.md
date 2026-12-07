# Oracle Cloud Always Free — Airdraft Relay Kurulum Rehberi

Bu rehberle **0 ₺** maliyetle, domain satın almadan bile gerçek SSL sertifikalı (`wss://`) 7/24 çalışan Airdraft Relay sunucusu kurarsın.

## 1. VM Oluşturma (Oracle Console)
- **Home Region:** `Germany Central (Frankfurt)` veya `Italy Northwest (Milan)` *(Türkiye'ye ~40–50 ms ping)*
- **Image:** `Ubuntu 24.04 Minimal` (veya Standard)
- **Shape:** `VM.Standard.A1.Flex` (ARM — 2 OCPU, 12 GB RAM) veya boş değilse `VM.Standard.E2.1.Micro` (AMD — 1 GB RAM fazlasıyla yeterli)
- **Networking:** Public IPv4 adresi açık olsun.

## 2. Port 80 ve 443'ü Açma
1. Oracle Console → **Virtual Cloud Networks → Default VCN → Security Lists → Ingress Rules** ekle:
   - Source CIDR: `0.0.0.0/0`, Protocol: `TCP`, Destination Port: `80,443`
2. Sunucuya SSH ile bağlanıp Oracle Ubuntu'nun varsayılan `iptables` engelini aç:
   ```bash
   sudo iptables -I INPUT 6 -m state --state NEW -p tcp --dport 80 -j ACCEPT
   sudo iptables -I INPUT 6 -m state --state NEW -p tcp --dport 443 -j ACCEPT
   sudo netfilter-persistent save
   ```

## 3. Docker Kur ve Relay'i Başlat
```bash
# Docker kurulumu
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker $USER && newgrp docker

# Projeyi kopyala veya git clone yap, ardından deploy klasörüne gir:
cd airdraft/deploy

# Domain'in yoksa Oracle Public IP'nin sonuna .sslip.io ekleyerek anında ücretsiz HTTPS/WSS al:
# Örnek: AIRDRAFT_DOMAIN=129-159-10-20.sslip.io (veya kendi domainin: relay.airdraft.dev)
AIRDRAFT_DOMAIN=<PUBLIC_IP_TIRELI>.sslip.io docker compose up -d --build
```

## 4. Doğrula ve Kullan
```bash
curl https://<AIRDRAFT_DOMAIN>/healthz
# Çıktı: {"ok":true,"service":"airdraft-relay"}
```

Artık her yerden (4G/5G dahil!) Mac'inden şu komutla bağlanabilirsin:
```bash
export AIRDRAFT_RELAY=wss://<AIRDRAFT_DOMAIN>
airdraft pair
airdraft run
```
