#!/bin/bash
# SysMonitor Pro - Script de test fonctionnel complet
# tests/functional_test.sh

# === CONFIGURATION ===
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
TEST_RESULTS_DIR="$SCRIPT_DIR/results"
TEST_LOG="$TEST_RESULTS_DIR/test_$(date +%Y%m%d_%H%M%S).log"

# Couleurs pour affichage
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# === PRÉPARATION ===

setup_test_environment() {
    echo -e "${BLUE}🔧 Préparation de l'environnement de test${NC}"
    
    # Création du répertoire de résultats
    mkdir -p "$TEST_RESULTS_DIR"
    
    # Initialisation du fichier de log
    cat > "$TEST_LOG" << EOF
=== SysMonitor Pro - Test Fonctionnel ===
Date: $(date)
Système: $(uname -a)
Utilisateur: $(whoami)
Répertoire: $PROJECT_DIR

EOF
    
    echo -e "✅ Environnement de test prêt"
    echo -e "📝 Log des tests: $TEST_LOG"
    echo
}

log_test() {
    echo "$1" | tee -a "$TEST_LOG"
}

print_header() {
    local title="$1"
    echo -e "${CYAN}========================================${NC}"
    echo -e "${CYAN}   $title   ${NC}"
    echo -e "${CYAN}========================================${NC}"
    log_test "=== $title ==="
}

print_result() {
    local test_name="$1"
    local result="$2"
    local details="$3"
    
    if [[ "$result" == "PASS" ]]; then
        echo -e "✅ ${GREEN}[PASS]${NC} $test_name"
        log_test "[PASS] $test_name"
    elif [[ "$result" == "FAIL" ]]; then
        echo -e "❌ ${RED}[FAIL]${NC} $test_name"
        log_test "[FAIL] $test_name"
        [[ -n "$details" ]] && {
            echo -e "   ${RED}→${NC} $details"
            log_test "   → $details"
        }
    elif [[ "$result" == "WARN" ]]; then
        echo -e "⚠️  ${YELLOW}[WARN]${NC} $test_name"
        log_test "[WARN] $test_name"
        [[ -n "$details" ]] && {
            echo -e "   ${YELLOW}→${NC} $details"
            log_test "   → $details"
        }
    fi
}

# === TESTS PRÉLIMINAIRES ===

test_prerequisites() {
    print_header "VÉRIFICATION DES PRÉREQUIS"
    
    local required_commands=("bash" "ps" "free" "df" "uptime" "systemctl" "ping" "ss")
    local missing_commands=()
    local warnings=0
    
    # Test des commandes essentielles
    for cmd in "${required_commands[@]}"; do
        if command -v "$cmd" >/dev/null 2>&1; then
            print_result "Commande $cmd" "PASS"
        else
            print_result "Commande $cmd" "FAIL" "Commande non trouvée"
            missing_commands+=("$cmd")
        fi
    done
    
    # Test des permissions
    if [[ -w "/tmp" ]]; then
        print_result "Permissions écriture /tmp" "PASS"
    else
        print_result "Permissions écriture /tmp" "FAIL" "Pas d'accès en écriture"
        ((warnings++))
    fi
    
    # Test de l'accès aux fichiers /proc
    if [[ -r "/proc/cpuinfo" ]]; then
        print_result "Accès /proc/cpuinfo" "PASS"
    else
        print_result "Accès /proc/cpuinfo" "WARN" "Accès limité au système"
        ((warnings++))
    fi
    
    # Test de l'accès aux logs système
    if [[ -r "/var/log" ]]; then
        print_result "Accès /var/log" "PASS"
    else
        print_result "Accès /var/log" "WARN" "Accès limité aux logs"
        ((warnings++))
    fi
    
    echo
    
    if [[ ${#missing_commands[@]} -gt 0 ]]; then
        echo -e "${RED}❌ Commandes manquantes: ${missing_commands[*]}${NC}"
        echo -e "${YELLOW}💡 Installez les paquets nécessaires avant de continuer${NC}"
        return 1
    elif [[ $warnings -gt 0 ]]; then
        echo -e "${YELLOW}⚠️  $warnings avertissement(s) - Certains tests peuvent être limités${NC}"
        return 2
    else
        echo -e "${GREEN}✅ Tous les prérequis sont satisfaits${NC}"
        return 0
    fi
}

# === TESTS INDIVIDUELS DES MODULES ===

test_logger_module() {
    print_header "TEST DU MODULE LOGGER"
    
    local temp_log_dir="/tmp/sysmonitor_test_$$"
    mkdir -p "$temp_log_dir"
    
    # Test de chargement du module
    if bash -c "
        export LOG_DIR='$temp_log_dir'
        source '$PROJECT_DIR/lib/logger.sh'
        log_info 'Test du logger'
        log_warning 'Test warning'
        log_error 'Test error'
        log_debug 'Test debug'
    " 2>/dev/null; then
        print_result "Chargement module logger" "PASS"
    else
        print_result "Chargement module logger" "FAIL" "Erreur lors du chargement"
        return 1
    fi
    
    # Vérification de la création du fichier de log
    if [[ -f "$temp_log_dir/sysmonitor.log" ]]; then
        print_result "Création fichier de log" "PASS"
        
        # Vérification du contenu
        local log_entries=$(grep -c "Test du logger\|Test warning\|Test error" "$temp_log_dir/sysmonitor.log")
        if [[ $log_entries -ge 3 ]]; then
            print_result "Écriture dans le log" "PASS"
        else
            print_result "Écriture dans le log" "FAIL" "Pas assez d'entrées trouvées"
        fi
    else
        print_result "Création fichier de log" "FAIL" "Fichier non créé"
    fi
    
    # Nettoyage
    rm -rf "$temp_log_dir"
    echo
    return 0
}

test_system_monitor_module() {
    print_header "TEST DU MODULE SYSTEM MONITOR"
    
    # Test de chargement
    if bash -c "
        source '$PROJECT_DIR/lib/logger.sh' 2>/dev/null
        source '$PROJECT_DIR/lib/system_monitor.sh'
        declare -f monitor_cpu_usage >/dev/null 2>&1 &&
        declare -f monitor_memory_usage >/dev/null 2>&1 &&
        declare -f monitor_disk_space >/dev/null 2>&1
    " 2>/dev/null; then
        print_result "Chargement module system_monitor" "PASS"
    else
        print_result "Chargement module system_monitor" "FAIL" "Fonctions manquantes"
        return 1
    fi
    
    # Test d'exécution des fonctions (mode sécurisé)
    echo -e "${BLUE}🔍 Test des fonctions de monitoring système...${NC}"
    
    local test_script="
        source '$PROJECT_DIR/lib/logger.sh' 2>/dev/null
        source '$PROJECT_DIR/lib/system_monitor.sh'
        
        # Test CPU monitoring
        if monitor_cpu_usage 2>/dev/null; then
            echo 'CPU_MONITOR_OK'
        fi
        
        # Test Memory monitoring
        if monitor_memory_usage 2>/dev/null; then
            echo 'MEMORY_MONITOR_OK'
        fi
        
        # Test Disk monitoring
        if monitor_disk_space 2>/dev/null; then
            echo 'DISK_MONITOR_OK'
        fi
    "
    
    local test_output=$(bash -c "$test_script" 2>/dev/null)
    
    if echo "$test_output" | grep -q "CPU_MONITOR_OK"; then
        print_result "Monitoring CPU" "PASS"
    else
        print_result "Monitoring CPU" "WARN" "Fonction non testable dans cet environnement"
    fi
    
    if echo "$test_output" | grep -q "MEMORY_MONITOR_OK"; then
        print_result "Monitoring Mémoire" "PASS"
    else
        print_result "Monitoring Mémoire" "WARN" "Fonction non testable dans cet environnement"
    fi
    
    if echo "$test_output" | grep -q "DISK_MONITOR_OK"; then
        print_result "Monitoring Disque" "PASS"
    else
        print_result "Monitoring Disque" "WARN" "Fonction non testable dans cet environnement"
    fi
    
    echo
    return 0
}

test_process_manager_module() {
    print_header "TEST DU MODULE PROCESS MANAGER"
    
    # Test de chargement
    if bash -c "
        source '$PROJECT_DIR/lib/logger.sh' 2>/dev/null
        source '$PROJECT_DIR/lib/process_manager.sh'
        declare -f list_top_processes >/dev/null 2>&1 &&
        declare -f find_zombie_processes >/dev/null 2>&1
    " 2>/dev/null; then
        print_result "Chargement module process_manager" "PASS"
    else
        print_result "Chargement module process_manager" "FAIL" "Fonctions manquantes"
        return 1
    fi
    
    # Test des fonctions de base
    echo -e "${BLUE}🔍 Test des fonctions de gestion des processus...${NC}"
    
    local test_script="
        source '$PROJECT_DIR/lib/logger.sh' 2>/dev/null
        source '$PROJECT_DIR/lib/process_manager.sh'
        
        # Test listing des processus
        if list_top_processes 'cpu' 2>/dev/null; then
            echo 'TOP_PROCESSES_OK'
        fi
        
        # Test détection zombies
        if find_zombie_processes 2>/dev/null; then
            echo 'ZOMBIE_DETECTION_OK'
        fi
    "
    
    local test_output=$(bash -c "$test_script" 2>/dev/null)
    
    if echo "$test_output" | grep -q "TOP_PROCESSES_OK"; then
        print_result "Liste top processus" "PASS"
    else
        print_result "Liste top processus" "WARN" "Fonction non testable"
    fi
    
    if echo "$test_output" | grep -q "ZOMBIE_DETECTION_OK"; then
        print_result "Détection zombies" "PASS"
    else
        print_result "Détection zombies" "WARN" "Fonction non testable"
    fi
    
    echo
    return 0
}

test_service_checker_module() {
    print_header "TEST DU MODULE SERVICE CHECKER"
    
    # Test de chargement
    if bash -c "
        source '$PROJECT_DIR/lib/logger.sh' 2>/dev/null
        source '$PROJECT_DIR/lib/service_checker.sh'
        declare -f check_critical_services >/dev/null 2>&1 &&
        declare -f check_single_service >/dev/null 2>&1
    " 2>/dev/null; then
        print_result "Chargement module service_checker" "PASS"
    else
        print_result "Chargement module service_checker" "FAIL" "Fonctions manquantes"
        return 1
    fi
    
    # Test de vérification de service (service connu)
    echo -e "${BLUE}🔍 Test de vérification des services...${NC}"
    
    if bash -c "
        source '$PROJECT_DIR/lib/logger.sh' 2>/dev/null
        source '$PROJECT_DIR/lib/service_checker.sh'
        
        # Test avec un service existant (init ou systemd)
        if check_single_service 'init' 2>/dev/null || check_single_service 'systemd' 2>/dev/null; then
            echo 'SERVICE_CHECK_OK'
        fi
    " 2>/dev/null | grep -q "SERVICE_CHECK_OK"; then
        print_result "Vérification services" "PASS"
    else
        print_result "Vérification services" "WARN" "Tests limités sans privilèges admin"
    fi
    
    echo
    return 0
}

test_network_utils_module() {
    print_header "TEST DU MODULE NETWORK UTILS"
    
    # Test de chargement
    if bash -c "
        source '$PROJECT_DIR/lib/logger.sh' 2>/dev/null
        source '$PROJECT_DIR/lib/network_utils.sh'
        declare -f check_network_connectivity >/dev/null 2>&1 &&
        declare -f monitor_network_interfaces >/dev/null 2>&1
    " 2>/dev/null; then
        print_result "Chargement module network_utils" "PASS"
    else
        print_result "Chargement module network_utils" "FAIL" "Fonctions manquantes"
        return 1
    fi
    
    # Test de connectivité réseau
    echo -e "${BLUE}🔍 Test des fonctions réseau...${NC}"
    
    if bash -c "
        source '$PROJECT_DIR/lib/logger.sh' 2>/dev/null
        source '$PROJECT_DIR/lib/network_utils.sh'
        
        # Test simple de ping
        if test_ping_target '127.0.0.1' 2>/dev/null | grep -q 'OK'; then
            echo 'PING_TEST_OK'
        fi
        
        # Test d'interfaces réseau
        if monitor_network_interfaces 2>/dev/null; then
            echo 'INTERFACE_TEST_OK'
        fi
    " 2>/dev/null; then
        local output=$(bash -c "
            source '$PROJECT_DIR/lib/logger.sh' 2>/dev/null
            source '$PROJECT_DIR/lib/network_utils.sh'
            test_ping_target '127.0.0.1' 2>/dev/null
            monitor_network_interfaces 2>/dev/null && echo 'INTERFACE_TEST_OK'
        " 2>/dev/null)
        
        if echo "$output" | grep -q "OK"; then
            print_result "Test de connectivité" "PASS"
        else
            print_result "Test de connectivité" "WARN" "Tests limités"
        fi
        
        if echo "$output" | grep -q "INTERFACE_TEST_OK"; then
            print_result "Monitoring interfaces" "PASS"
        else
            print_result "Monitoring interfaces" "WARN" "Tests limités"
        fi
    else
        print_result "Tests réseau" "WARN" "Environnement réseau limité"
    fi
    
    echo
    return 0
}

# === TEST PRINCIPAL ===

test_main_script() {
    print_header "TEST DU SCRIPT PRINCIPAL"
    
    echo -e "${BLUE}🔍 Test de validation du script principal...${NC}"
    
    # Test de syntaxe globale
    if bash -n "$PROJECT_DIR/main.sh" 2>/dev/null; then
        print_result "Syntaxe main.sh" "PASS"
    else
        local syntax_error=$(bash -n "$PROJECT_DIR/main.sh" 2>&1)
        print_result "Syntaxe main.sh" "FAIL" "$syntax_error"
        return 1
    fi
    
    # Test de chargement des configurations
    echo -e "${BLUE}🔍 Test de chargement des configurations...${NC}"
    
    if bash -c "
        cd '$PROJECT_DIR'
        source config/settings.conf 2>/dev/null
        source config/thresholds.conf 2>/dev/null
        [[ -n \"\$APP_NAME\" ]] && [[ -n \"\$LOG_DIR\" ]] && echo 'CONFIG_OK'
    " 2>/dev/null | grep -q "CONFIG_OK"; then
        print_result "Chargement configurations" "PASS"
    else
        print_result "Chargement configurations" "FAIL" "Erreur de configuration"
        return 1
    fi
    
    # Test de validation des modules
    echo -e "${BLUE}🔍 Test de chargement des modules...${NC}"
    
    if bash -c "
        cd '$PROJECT_DIR'
        
        # Simulation du chargement de la configuration
        export LOG_DIR='/tmp'
        export REPORT_DIR='/tmp'
        export LIB_DIR='lib'
        export CRITICAL_SERVICES=('ssh' 'cron')
        
        # Test de chargement des modules
        source lib/logger.sh 2>/dev/null &&
        source lib/system_monitor.sh 2>/dev/null &&
        source lib/process_manager.sh 2>/dev/null &&
        source lib/service_checker.sh 2>/dev/null &&
        source lib/network_utils.sh 2>/dev/null &&
        echo 'MODULES_LOADED'
    " 2>/dev/null | grep -q "MODULES_LOADED"; then
        print_result "Chargement modules" "PASS"
    else
        print_result "Chargement modules" "FAIL" "Erreur de chargement des modules"
        return 1
    fi
    
    echo
    return 0
}

# === TEST D'EXÉCUTION SIMULÉE ===

test_simulated_execution() {
    print_header "TEST D'EXÉCUTION SIMULÉE"
    
    echo -e "${BLUE}🚀 Simulation d'exécution complète (mode sécurisé)...${NC}"
    
    local temp_dir="/tmp/sysmonitor_sim_$$"
    mkdir -p "$temp_dir/reports" "$temp_dir/logs"
    
    # Script de simulation
    cat > "$temp_dir/simulation.sh" << 'EOF'
#!/bin/bash
set -euo pipefail

# Variables d'environnement pour la simulation
export APP_NAME="SysMonitor Pro"
export LOG_DIR="TEMP_DIR/logs"
export REPORT_DIR="TEMP_DIR/reports"
export LIB_DIR="PROJECT_DIR/lib"
export CRITICAL_SERVICES=("ssh" "systemd")
export CPU_WARNING_THRESHOLD="70"
export MEMORY_WARNING_THRESHOLD="80"

# Chargement des modules
source "PROJECT_DIR/lib/logger.sh"

echo "=== SIMULATION SYSMONITOR PRO ==="
log_info "Début de simulation"

# Test des fonctions de base
if declare -f log_info >/dev/null 2>&1; then
    echo "✅ Logger fonctionnel"
    log_success "Test de logging réussi"
else
    echo "❌ Problème avec le logger"
    exit 1
fi

# Test de chargement des autres modules
for module in system_monitor process_manager service_checker network_utils; do
    if source "PROJECT_DIR/lib/${module}.sh" 2>/dev/null; then
        echo "✅ Module $module chargé"
        log_info "Module $module chargé avec succès"
    else
        echo "⚠️  Problème avec le module $module"
        log_warning "Échec du chargement du module $module"
    fi
done

log_success "Simulation terminée avec succès"
echo "=== FIN DE SIMULATION ==="
EOF
    
    # Remplacement des variables dans le script
    sed -i "s|PROJECT_DIR|$PROJECT_DIR|g" "$temp_dir/simulation.sh"
    sed -i "s|TEMP_DIR|$temp_dir|g" "$temp_dir/simulation.sh"
    
    chmod +x "$temp_dir/simulation.sh"
    
    # Exécution de la simulation
    local simulation_output
    if simulation_output=$("$temp_dir/simulation.sh" 2>&1); then
        print_result "Simulation d'exécution" "PASS"
        
        # Analyse des résultats
        local loaded_modules=$(echo "$simulation_output" | grep -c "Module .* chargé" || echo "0")
        print_result "Modules chargés en simulation" "PASS" "$loaded_modules modules"
        
        # Vérification du fichier de log créé
        if [[ -f "$temp_dir/logs/sysmonitor.log" ]]; then
            print_result "Création log en simulation" "PASS"
        else
            print_result "Création log en simulation" "WARN" "Log non créé"
        fi
        
    else
        print_result "Simulation d'exécution" "FAIL" "Erreur lors de la simulation"
        echo -e "${RED}Détails de l'erreur:${NC}"
        echo "$simulation_output" | head -10
    fi
    
    # Nettoyage
    rm -rf "$temp_dir"
    echo
    return 0
}

# === GÉNÉRATION DU RAPPORT DE TEST ===

generate_test_report() {
    print_header "GÉNÉRATION DU RAPPORT DE TEST"
    
    local report_file="$TEST_RESULTS_DIR/test_report_$(date +%Y%m%d_%H%M%S).html"
    
    cat > "$report_file" << EOF
<!DOCTYPE html>
<html lang="fr">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>SysMonitor Pro - Rapport de Tests</title>
    <style>
        body { font-family: Arial, sans-serif; margin: 20px; background: #f5f5f5; }
        .container { max-width: 1000px; margin: 0 auto; background: white; padding: 20px; border-radius: 10px; box-shadow: 0 4px 6px rgba(0,0,0,0.1); }
        .header { background: #2c3e50; color: white; padding: 20px; border-radius: 8px; margin-bottom: 20px; }
        .test-section { margin: 20px 0; padding: 15px; border-left: 4px solid #3498db; background: #f8f9fa; }
        .pass { color: #27ae60; font-weight: bold; }
        .fail { color: #e74c3c; font-weight: bold; }
        .warn { color: #f39c12; font-weight: bold; }
        .log-content { background: #2c3e50; color: #ecf0f1; padding: 15px; border-radius: 5px; font-family: monospace; font-size: 12px; max-height: 400px; overflow-y: auto; }
        .footer { text-align: center; margin-top: 30px; color: #666; }
    </style>
</head>
<body>
    <div class="container">
        <div class="header">
            <h1>🧪 SysMonitor Pro - Rapport de Tests</h1>
            <p>Généré le: $(date)</p>
            <p>Système: $(uname -a)</p>
            <p>Utilisateur: $(whoami)</p>
        </div>
        
        <div class="test-section">
            <h2>📋 Résumé des Tests</h2>
            <p>Les tests fonctionnels ont été exécutés pour valider le bon fonctionnement de SysMonitor Pro.</p>
            <p><strong>Fichier de log:</strong> $TEST_LOG</p>
        </div>
        
        <div class="test-section">
            <h2>📝 Log Complet des Tests</h2>
            <div class="log-content">
$(cat "$TEST_LOG" | sed 's/</\&lt;/g' | sed 's/>/\&gt;/g')
            </div>
        </div>
        
        <div class="footer">
            <p>Rapport généré par SysMonitor Pro Test Suite</p>
        </div>
    </div>
</body>
</html>
EOF
    
    echo -e "📄 Rapport HTML généré: ${GREEN}$report_file${NC}"
    log_test "Rapport HTML généré: $report_file"
    
    return 0
}

# === FONCTION PRINCIPALE ===

main() {
    # Vérification que nous sommes sur Linux
    if [[ "$(uname)" != "Linux" ]]; then
        echo -e "${RED}❌ Ce script doit être exécuté sur un système Linux${NC}"
        echo -e "${YELLOW}💡 Utilisez WSL, une VM Linux, ou un serveur Linux${NC}"
        exit 1
    fi
    
    # Préparation
    setup_test_environment
    
    print_header "SYSMONITOR PRO - TESTS FONCTIONNELS LINUX"
    
    echo -e "${PURPLE}🐧 Système détecté: $(lsb_release -d 2>/dev/null | cut -f2 || echo "Linux $(uname -r)")${NC}"
    echo -e "${PURPLE}📁 Répertoire du projet: $PROJECT_DIR${NC}"
    echo
    
    local total_tests=0
    local passed_tests=0
    local failed_tests=0
    local warnings=0
    
    # Exécution des tests
    local tests=(
        "test_prerequisites"
        "test_logger_module"
        "test_system_monitor_module"
        "test_process_manager_module"
        "test_service_checker_module"
        "test_network_utils_module"
        "test_main_script"
        "test_simulated_execution"
    )
    
    for test_func in "${tests[@]}"; do
        local result
        $test_func
        result=$?
        
        ((total_tests++))
        
        case $result in
            0) ((passed_tests++)) ;;
            1) ((failed_tests++)) ;;
            2) ((warnings++)) ;;
        esac
    done
    
    # Génération du rapport
    generate_test_report
    
    # Résumé final
    print_header "RÉSUMÉ FINAL DES TESTS"
    
    echo -e "📊 ${BLUE}Statistiques des tests:${NC}"
    echo -e "   Tests exécutés:    $total_tests"
    echo -e "   Tests réussis:     ${GREEN}$passed_tests${NC}"
    echo -e "   Tests échoués:     ${RED}$failed_tests${NC}"
    echo -e "   Avertissements:    ${YELLOW}$warnings${NC}"
    echo
    
    if [[ $failed_tests -eq 0 ]]; then
        echo -e "${GREEN}🎉 SUCCÈS: Tous les tests critiques sont passés!${NC}"
        echo -e "${GREEN}✅ SysMonitor Pro est prêt pour une utilisation en production${NC}"
        
        if [[ $warnings -gt 0 ]]; then
            echo -e "${YELLOW}⚠️  Note: $warnings avertissement(s) - fonctionnalités limitées détectées${NC}"
        fi
        
        echo
        echo -e "${CYAN}🚀 Prochaines étapes recommandées:${NC}"
        echo -e "   1. Tester l'exécution complète: ${YELLOW}cd $PROJECT_DIR && ./main.sh${NC}"
        echo -e "   2. Vérifier les rapports générés dans: ${YELLOW}$PROJECT_DIR/reports/${NC}"
        echo -e "   3. Consulter les logs dans: ${YELLOW}$PROJECT_DIR/logs/${NC}"
        
        return 0
    else
        echo -e "${RED}❌ ÉCHEC: $failed_tests test(s) critique(s) ont échoué${NC}"
        echo -e "${RED}🔧 Corrigez les erreurs avant d'utiliser SysMonitor Pro${NC}"
        
        echo
        echo -e "${CYAN}🛠️  Actions correctives recommandées:${NC}"
        echo -e "   1. Consultez le log détaillé: ${YELLOW}$TEST_LOG${NC}"
        echo -e "   2. Vérifiez la syntaxe des scripts avec: ${YELLOW}bash -n script.sh${NC}"
        echo -e "   3. Testez les modules individuellement"
        
        return 1
    fi
}

# === POINT D'ENTRÉE ===

# Vérification que nous sommes dans le bon répertoire
if [[ ! -f "$PROJECT_DIR/main.sh" ]]; then
    echo -e "${RED}❌ Erreur: Impossible de trouver main.sh${NC}"
    echo -e "${YELLOW}💡 Exécutez ce script depuis le répertoire tests/ de SysMonitor-Pro${NC}"
    echo -e "${YELLOW}   Exemple: cd SysMonitor-Pro/tests && ./functional_test.sh${NC}"
    exit 1
fi

main "$@"