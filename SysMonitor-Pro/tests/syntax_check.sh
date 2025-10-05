#!/bin/bash
# SysMonitor Pro - Script de test de syntaxe
# tests/syntax_check.sh

# === CONFIGURATION ===
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
LIB_DIR="$PROJECT_DIR/lib"
CONFIG_DIR="$PROJECT_DIR/config"

# Couleurs pour affichage
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# === FONCTIONS DE TEST ===

print_header() {
    echo -e "${BLUE}========================================${NC}"
    echo -e "${BLUE}   SysMonitor Pro - Test de Syntaxe    ${NC}"
    echo -e "${BLUE}========================================${NC}"
    echo
}

print_result() {
    local test_name="$1"
    local result="$2"
    local details="$3"
    
    if [[ "$result" == "PASS" ]]; then
        echo -e "✅ ${GREEN}[PASS]${NC} $test_name"
    elif [[ "$result" == "FAIL" ]]; then
        echo -e "❌ ${RED}[FAIL]${NC} $test_name"
        [[ -n "$details" ]] && echo -e "   ${RED}→${NC} $details"
    elif [[ "$result" == "WARN" ]]; then
        echo -e "⚠️  ${YELLOW}[WARN]${NC} $test_name"
        [[ -n "$details" ]] && echo -e "   ${YELLOW}→${NC} $details"
    fi
}

# === TESTS DE STRUCTURE ===

test_project_structure() {
    echo -e "${BLUE}📁 Test de la structure du projet${NC}"
    
    local required_dirs=("lib" "config" "reports" "logs")
    local required_files=("main.sh")
    local lib_files=("logger.sh" "system_monitor.sh" "process_manager.sh" "service_checker.sh" "network_utils.sh")
    local config_files=("settings.conf" "thresholds.conf")
    
    # Test des répertoires
    for dir in "${required_dirs[@]}"; do
        if [[ -d "$PROJECT_DIR/$dir" ]]; then
            print_result "Répertoire $dir" "PASS"
        else
            print_result "Répertoire $dir" "FAIL" "Répertoire manquant"
            return 1
        fi
    done
    
    # Test des fichiers principaux
    for file in "${required_files[@]}"; do
        if [[ -f "$PROJECT_DIR/$file" ]]; then
            print_result "Fichier $file" "PASS"
        else
            print_result "Fichier $file" "FAIL" "Fichier manquant"
            return 1
        fi
    done
    
    # Test des modules lib
    for file in "${lib_files[@]}"; do
        if [[ -f "$LIB_DIR/$file" ]]; then
            print_result "Module lib/$file" "PASS"
        else
            print_result "Module lib/$file" "FAIL" "Module manquant"
            return 1
        fi
    done
    
    # Test des fichiers de configuration
    for file in "${config_files[@]}"; do
        if [[ -f "$CONFIG_DIR/$file" ]]; then
            print_result "Config $file" "PASS"
        else
            print_result "Config $file" "FAIL" "Configuration manquante"
            return 1
        fi
    done
    
    echo
    return 0
}

# === TESTS DE SYNTAXE BASH ===

test_bash_syntax() {
    echo -e "${BLUE}🔍 Test de syntaxe Bash${NC}"
    
    local files_to_check=("$PROJECT_DIR/main.sh")
    
    # Ajout des modules lib
    for lib_file in "$LIB_DIR"/*.sh; do
        [[ -f "$lib_file" ]] && files_to_check+=("$lib_file")
    done
    
    local syntax_errors=0
    
    for file in "${files_to_check[@]}"; do
        if [[ -f "$file" ]]; then
            local filename=$(basename "$file")
            
            # Test de syntaxe bash
            if bash -n "$file" 2>/dev/null; then
                print_result "Syntaxe $filename" "PASS"
            else
                local error_details=$(bash -n "$file" 2>&1 | head -3)
                print_result "Syntaxe $filename" "FAIL" "$error_details"
                ((syntax_errors++))
            fi
        fi
    done
    
    echo
    return $syntax_errors
}

# === TESTS DE CONFIGURATION ===

test_configuration_validity() {
    echo -e "${BLUE}⚙️  Test de validité des configurations${NC}"
    
    # Test settings.conf
    local settings_file="$CONFIG_DIR/settings.conf"
    if [[ -f "$settings_file" ]]; then
        # Vérification que le fichier peut être sourcé
        if bash -c "source '$settings_file'" 2>/dev/null; then
            print_result "Configuration settings.conf" "PASS"
        else
            local error_details=$(bash -c "source '$settings_file'" 2>&1 | head -2)
            print_result "Configuration settings.conf" "FAIL" "$error_details"
            return 1
        fi
        
        # Vérification des variables critiques
        local critical_vars=("APP_NAME" "LOG_DIR" "REPORT_DIR")
        local missing_vars=()
        
        for var in "${critical_vars[@]}"; do
            if ! grep -q "^${var}=" "$settings_file"; then
                missing_vars+=("$var")
            fi
        done
        
        if [[ ${#missing_vars[@]} -eq 0 ]]; then
            print_result "Variables critiques settings.conf" "PASS"
        else
            print_result "Variables critiques settings.conf" "WARN" "Variables manquantes: ${missing_vars[*]}"
        fi
    fi
    
    # Test thresholds.conf
    local thresholds_file="$CONFIG_DIR/thresholds.conf"
    if [[ -f "$thresholds_file" ]]; then
        if bash -c "source '$thresholds_file'" 2>/dev/null; then
            print_result "Configuration thresholds.conf" "PASS"
        else
            local error_details=$(bash -c "source '$thresholds_file'" 2>&1 | head -2)
            print_result "Configuration thresholds.conf" "FAIL" "$error_details"
            return 1
        fi
    fi
    
    echo
    return 0
}

# === TESTS DE FONCTIONS ===

test_function_definitions() {
    echo -e "${BLUE}🔧 Test de définition des fonctions${NC}"
    
    local main_functions=(
        "load_configuration" "load_modules" "initialize_monitoring"
        "run_complete_monitoring" "generate_system_report"
    )
    
    local logger_functions=(
        "log_info" "log_warning" "log_error" "log_critical" "log_debug"
    )
    
    local system_functions=(
        "monitor_cpu_usage" "monitor_memory_usage" "monitor_disk_space"
        "run_system_monitoring"
    )
    
    # Test des fonctions principales
    if bash -c "
        source '$PROJECT_DIR/main.sh' 2>/dev/null
        for func in ${main_functions[*]}; do
            if ! declare -f \$func >/dev/null 2>&1; then
                echo \"Missing: \$func\"
                exit 1
            fi
        done
    " 2>/dev/null; then
        print_result "Fonctions principales main.sh" "PASS"
    else
        print_result "Fonctions principales main.sh" "FAIL" "Certaines fonctions manquantes"
    fi
    
    # Test des fonctions de logging
    if bash -c "
        source '$LIB_DIR/logger.sh' 2>/dev/null
        for func in ${logger_functions[*]}; do
            if ! declare -f \$func >/dev/null 2>&1; then
                echo \"Missing: \$func\"
                exit 1
            fi
        done
    " 2>/dev/null; then
        print_result "Fonctions de logging" "PASS"
    else
        print_result "Fonctions de logging" "FAIL" "Certaines fonctions manquantes"
    fi
    
    echo
    return 0
}

# === TESTS D'INTÉGRATION ===

test_module_integration() {
    echo -e "${BLUE}🔗 Test d'intégration des modules${NC}"
    
    # Test de chargement des modules
    if bash -c "
        cd '$PROJECT_DIR'
        source config/settings.conf 2>/dev/null
        source config/thresholds.conf 2>/dev/null
        source lib/logger.sh 2>/dev/null
        source lib/system_monitor.sh 2>/dev/null
        source lib/process_manager.sh 2>/dev/null
        source lib/service_checker.sh 2>/dev/null
        source lib/network_utils.sh 2>/dev/null
        echo 'All modules loaded successfully'
    " 2>/dev/null; then
        print_result "Chargement des modules" "PASS"
    else
        print_result "Chargement des modules" "FAIL" "Erreur lors du chargement"
        return 1
    fi
    
    # Test de compatibilité des dépendances
    local dependency_errors=0
    
    # Vérifier que les modules peuvent accéder aux fonctions de logging
    if bash -c "
        cd '$PROJECT_DIR'
        source lib/logger.sh 2>/dev/null
        source lib/system_monitor.sh 2>/dev/null
        declare -f log_info >/dev/null 2>&1
    " 2>/dev/null; then
        print_result "Dépendances logging" "PASS"
    else
        print_result "Dépendances logging" "FAIL" "Les modules ne peuvent pas accéder au logging"
        ((dependency_errors++))
    fi
    
    echo
    return $dependency_errors
}

# === FONCTION PRINCIPALE ===

run_all_tests() {
    print_header
    
    local total_tests=0
    local passed_tests=0
    local failed_tests=0
    
    # Structure du projet
    if test_project_structure; then
        ((passed_tests++))
    else
        ((failed_tests++))
    fi
    ((total_tests++))
    
    # Syntaxe Bash
    local syntax_result
    test_bash_syntax
    syntax_result=$?
    if [[ $syntax_result -eq 0 ]]; then
        ((passed_tests++))
    else
        ((failed_tests++))
    fi
    ((total_tests++))
    
    # Configuration
    if test_configuration_validity; then
        ((passed_tests++))
    else
        ((failed_tests++))
    fi
    ((total_tests++))
    
    # Fonctions
    if test_function_definitions; then
        ((passed_tests++))
    else
        ((failed_tests++))
    fi
    ((total_tests++))
    
    # Intégration
    if test_module_integration; then
        ((passed_tests++))
    else
        ((failed_tests++))
    fi
    ((total_tests++))
    
    # Résumé
    echo -e "${BLUE}📊 Résumé des tests${NC}"
    echo -e "Tests exécutés: $total_tests"
    echo -e "Tests réussis:  ${GREEN}$passed_tests${NC}"
    echo -e "Tests échoués:  ${RED}$failed_tests${NC}"
    echo
    
    if [[ $failed_tests -eq 0 ]]; then
        echo -e "${GREEN}🎉 Tous les tests sont passés avec succès!${NC}"
        echo -e "${GREEN}Votre SysMonitor Pro est prêt pour les tests fonctionnels.${NC}"
        return 0
    else
        echo -e "${RED}❌ Certains tests ont échoué.${NC}"
        echo -e "${YELLOW}Corrigez les erreurs avant de passer aux tests fonctionnels.${NC}"
        return 1
    fi
}

# === POINT D'ENTRÉE ===

# Vérification que nous sommes dans le bon répertoire
if [[ ! -f "$PROJECT_DIR/main.sh" ]]; then
    echo -e "${RED}Erreur: Impossible de trouver main.sh${NC}"
    echo -e "${YELLOW}Assurez-vous d'être dans le répertoire SysMonitor-Pro${NC}"
    exit 1
fi

run_all_tests