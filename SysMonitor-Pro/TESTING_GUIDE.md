# 🐧 Guide de Test SysMonitor Pro sur Linux

## 📋 Vue d'Ensemble

Ce guide vous explique comment tester complètement votre système de monitoring SysMonitor Pro sur un environnement Linux.

## 🎯 Options pour Tester sur Linux

### Option 1: Windows Subsystem for Linux (WSL) - ⭐ Recommandé
```bash
# Installation de WSL2 (PowerShell en tant qu'administrateur)
wsl --install

# Ou installer Ubuntu spécifiquement
wsl --install -d Ubuntu

# Redémarrer Windows puis lancer Ubuntu
```

### Option 2: Machine Virtuelle Linux
- **VirtualBox** + Ubuntu/Debian
- **VMware** + CentOS/Ubuntu
- **Hyper-V** + Ubuntu

### Option 3: Serveur Linux Cloud
- **AWS EC2** (niveau gratuit)
- **DigitalOcean Droplet**
- **Google Cloud Platform**
- **Azure VM**

## 🚀 Instructions de Test Détaillées

### Étape 1: Transfert des Fichiers

#### Avec WSL:
```bash
# Depuis PowerShell, copier vers WSL
wsl
cd /home/$USER
mkdir -p sysmonitor-test
cp -r /mnt/c/Users/lenovo/Desktop/Devops/Brief-Simplone-Linux-Bash-script/SysMonitor-Pro/* ./sysmonitor-test/
cd sysmonitor-test
```

#### Avec VM/Serveur Linux:
```bash
# Utiliser SCP, SFTP, ou Git
git clone https://github.com/votre-username/SysMonitor-Pro.git
cd SysMonitor-Pro
```

### Étape 2: Préparation de l'Environnement

```bash
# Mise à jour du système
sudo apt update && sudo apt upgrade -y

# Installation des outils nécessaires
sudo apt install -y \
    bash \
    procps \
    net-tools \
    iputils-ping \
    systemctl \
    htop \
    curl \
    wget

# Permissions d'exécution
chmod +x main.sh
chmod +x tests/*.sh
chmod +x lib/*.sh
```

### Étape 3: Tests de Validation

#### Test 1: Vérification Syntaxique
```bash
cd SysMonitor-Pro
./tests/syntax_check.sh
```

#### Test 2: Tests Fonctionnels Complets
```bash
./tests/functional_test.sh
```

#### Test 3: Exécution Réelle
```bash
# Test d'exécution rapide (mode dry-run si disponible)
./main.sh --help

# Exécution complète
sudo ./main.sh

# Vérification des résultats
ls -la reports/
ls -la logs/
```

### Étape 4: Tests Spécialisés

#### Test des Modules Individuels:
```bash
# Test du logger
source lib/logger.sh
log_info "Test du logging"

# Test du monitoring système
source lib/system_monitor.sh
monitor_cpu_usage
monitor_memory_usage

# Test de la gestion des processus
source lib/process_manager.sh
list_top_processes cpu

# Test des services
source lib/service_checker.sh
check_critical_services

# Test réseau
source lib/network_utils.sh
check_network_connectivity
```

#### Test des Permissions et Sécurité:
```bash
# Test en tant qu'utilisateur normal
./main.sh

# Test avec sudo (pour accès complet)
sudo ./main.sh

# Vérification des fichiers créés
ls -la logs/ reports/
cat logs/sysmonitor.log
```

### Étape 5: Tests de Performance

```bash
# Test de charge avec monitoring
while true; do
    ./main.sh
    sleep 300  # 5 minutes
done &

# Monitoring des ressources pendant le test
htop
iostat 1
```

## 🔍 Validation des Résultats

### Critères de Réussite:

#### ✅ Tests Syntaxiques:
- [ ] Tous les scripts passent `bash -n`
- [ ] Aucune erreur de syntaxe
- [ ] Toutes les fonctions sont déclarées

#### ✅ Tests Fonctionnels:
- [ ] Tous les modules se chargent sans erreur
- [ ] Les fonctions de monitoring retournent des données
- [ ] Les fichiers de log sont créés
- [ ] Les rapports HTML sont générés

#### ✅ Tests d'Intégration:
- [ ] Le script principal s'exécute sans erreur
- [ ] Tous les modules communiquent correctement
- [ ] Les seuils d'alerte fonctionnent
- [ ] Les rapports contiennent des données réelles

### Fichiers à Vérifier:

```bash
# Structure des fichiers générés
SysMonitor-Pro/
├── logs/
│   ├── sysmonitor.log          # Log principal
│   ├── system_monitor.log      # Logs système
│   └── error.log              # Logs d'erreur
├── reports/
│   ├── system_report_*.html   # Rapports HTML
│   └── summary_*.txt          # Résumés
└── tests/results/
    ├── test_*.log             # Logs de tests
    └── test_report_*.html     # Rapports de tests
```

## 🐛 Dépannage Commun

### Problème: Permission Denied
```bash
# Solution
chmod +x main.sh lib/*.sh tests/*.sh
```

### Problème: Commande Non Trouvée
```bash
# Installation des dépendances manquantes
sudo apt install procps net-tools iputils-ping

# Vérification
which ps free df ping
```

### Problème: Accès aux Logs Système
```bash
# Ajouter l'utilisateur au groupe adm
sudo usermod -a -G adm $USER
newgrp adm

# Ou exécuter avec sudo
sudo ./main.sh
```

### Problème: Services Non Accessibles
```bash
# Vérifier systemctl
systemctl --version

# Alternative pour les containers
service --status-all
```

## 📊 Interprétation des Résultats

### Logs de Test:
```bash
# Consulter les résultats détaillés
cat tests/results/test_*.log

# Voir le rapport HTML dans un navigateur
firefox tests/results/test_report_*.html
```

### Métriques Importantes:
- **CPU Usage**: < 80% en fonctionnement normal
- **Memory Usage**: < 90% disponible
- **Disk Space**: > 10% libre
- **Load Average**: < nombre de CPU cores
- **Network Latency**: < 100ms pour localhost

## 🎯 Critères d'Évaluation DevOps

### Compétence C1 (Environnement):
- [ ] Installation réussie sur Linux
- [ ] Configuration des permissions
- [ ] Gestion des dépendances

### Compétence C3 (Infrastructure):
- [ ] Scripts fonctionnels
- [ ] Monitoring effectif
- [ ] Gestion des services

### Compétence C6 (Monitoring):
- [ ] Collecte de métriques
- [ ] Génération d'alertes
- [ ] Rapports automatisés

## 🚀 Optimisations et Améliorations

### Performance:
```bash
# Monitoring en arrière-plan
nohup ./main.sh > /dev/null 2>&1 &

# Cron job pour exécution automatique
crontab -e
# Ajouter: */5 * * * * /path/to/SysMonitor-Pro/main.sh
```

### Sécurité:
```bash
# Chiffrement des logs sensibles
gpg --symmetric logs/sysmonitor.log

# Restriction des permissions
chmod 700 logs/
chmod 600 logs/*.log
```

## 📝 Documentation du Test

Créez un fichier `TEST_RESULTS.md` avec:
- Date et environnement de test
- Résultats de chaque test
- Captures d'écran des rapports
- Problèmes rencontrés et solutions
- Recommandations d'amélioration

## 🎉 Validation Finale

Votre SysMonitor Pro est prêt si:
1. ✅ Tous les tests passent sans erreur critique
2. ✅ Les rapports HTML sont générés avec des données réelles
3. ✅ Le système fonctionne en continu sans crash
4. ✅ Les alertes sont déclenchées selon les seuils
5. ✅ La documentation est complète et claire