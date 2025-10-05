#!/bin/bash
# SysMonitor Pro - Module de vérification des services
# lib/service_checker.sh

# === CHARGEMENT DES DÉPENDANCES ===
SCRIPT_DIR="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
source "$SCRIPT_DIR/logger.sh" 2>/dev/null || {
    echo "Erreur: Impossible de charger le système de logging" >&2
    exit 1
}

# === VARIABLES GLOBALES ===
declare -A SERVICE_STATUS
declare -A SERVICE_METRICS
declare -A FAILED_SERVICES
declare -A SERVICE_RESTART_ATTEMPTS

# === VÉRIFICATION DES SERVICES CRITIQUES ===

check_critical_services() {
    log_debug "Début vérification des services critiques"
    
    local total_services=0
    local failed_count=0
    local degraded_count=0
    
    # Réinitialisation des données
    SERVICE_STATUS=()
    FAILED_SERVICES=()
    
    # Vérification de chaque service critique
    for service in "${CRITICAL_SERVICES[@]:-"ssh" "cron" "rsyslog" "systemd-networkd"}"; do
        ((total_services++))
        
        local status=$(check_single_service "$service")
        SERVICE_STATUS["$service"]="$status"
        
        case "$status" in
            "active")
                log_debug "Service $service is running normally"
                ;;
            "inactive"|"failed"|"dead")
                log_error "Critical service $service is $status"
                FAILED_SERVICES["$service"]="$status"
                ((failed_count++))
                ;;
            "degraded"|"degraded-performance")
                log_warning "Service $service is degraded: $status"
                ((degraded_count++))
                ;;
            "activating"|"deactivating")
                log_warning "Service $service is transitioning: $status"
                ;;
            "unknown")
                log_warning "Cannot determine status of service $service"
                ((degraded_count++))
                ;;
        esac
        
        # Vérification détaillée du service
        check_service_details "$service"
    done
    
    # Stockage des métriques
    SERVICE_METRICS[total_services]=$total_services
    SERVICE_METRICS[failed_services]=$failed_count
    SERVICE_METRICS[degraded_services]=$degraded_count
    SERVICE_METRICS[healthy_services]=$((total_services - failed_count - degraded_count))
    
    # Évaluation globale
    if [[ $failed_count -gt 0 ]]; then
        log_critical "$failed_count critical services are down"
        return 2
    elif [[ $degraded_count -gt 0 ]]; then
        log_warning "$degraded_count services are degraded"
        return 1
    else
        log_success "All $total_services critical services are healthy"
        return 0
    fi
}

# === VÉRIFICATION D'UN SERVICE INDIVIDUEL ===

check_single_service() {
    local service_name="$1"
    local status="unknown"
    
    # Méthode 1: systemctl (pour systemd)
    if command -v systemctl >/dev/null 2>&1; then
        # Vérification de l'état actif
        if systemctl is-active --quiet "$service_name" 2>/dev/null; then
            status="active"
        else
            # Obtention du statut détaillé
            local detailed_status=$(systemctl is-active "$service_name" 2>/dev/null)
            status="${detailed_status:-inactive}"
        fi
        
        # Vérification si le service est enabled
        local enabled_status=$(systemctl is-enabled "$service_name" 2>/dev/null)
        SERVICE_STATUS["${service_name}_enabled"]="$enabled_status"
        
    # Méthode 2: service (pour SysV)
    elif command -v service >/dev/null 2>&1; then
        if service "$service_name" status >/dev/null 2>&1; then
            status="active"
        else
            status="inactive"
        fi
        
    # Méthode 3: Vérification par processus
    else
        if pgrep "$service_name" >/dev/null 2>&1; then
            status="active"
        else
            status="inactive"
        fi
    fi
    
    echo "$status"
}

# === VÉRIFICATION DÉTAILLÉE D'UN SERVICE ===

check_service_details() {
    local service_name="$1"
    
    log_debug "Vérification détaillée du service $service_name"
    
    # Informations systemd si disponible
    if command -v systemctl >/dev/null 2>&1; then
        # Temps de démarrage
        local start_time=$(systemctl show "$service_name" --property=ActiveEnterTimestamp --value 2>/dev/null)
        if [[ -n "$start_time" && "$start_time" != "n/a" ]]; then
            SERVICE_STATUS["${service_name}_start_time"]="$start_time"
            
            # Calcul de l'uptime du service
            local start_epoch=$(date -d "$start_time" +%s 2>/dev/null)
            local current_epoch=$(date +%s)
            if [[ -n "$start_epoch" ]]; then
                local uptime_seconds=$((current_epoch - start_epoch))
                SERVICE_STATUS["${service_name}_uptime"]="$uptime_seconds"
            fi
        fi
        
        # Nombre de redémarrages
        local restart_count=$(systemctl show "$service_name" --property=NRestarts --value 2>/dev/null)
        SERVICE_STATUS["${service_name}_restarts"]="${restart_count:-0}"
        
        # PID principal
        local main_pid=$(systemctl show "$service_name" --property=MainPID --value 2>/dev/null)
        SERVICE_STATUS["${service_name}_pid"]="${main_pid:-0}"
        
        # Utilisation mémoire du service
        if [[ -n "$main_pid" && "$main_pid" != "0" && -d "/proc/$main_pid" ]]; then
            local memory_kb=$(awk '/VmRSS:/ {print $2}' "/proc/$main_pid/status" 2>/dev/null)
            SERVICE_STATUS["${service_name}_memory_kb"]="${memory_kb:-0}"
        fi
        
        # État de socket si applicable
        if systemctl list-unit-files "${service_name}.socket" --type=socket >/dev/null 2>&1; then
            local socket_status=$(systemctl is-active "${service_name}.socket" 2>/dev/null)
            SERVICE_STATUS["${service_name}_socket"]="$socket_status"
        fi
    fi
    
    # Vérification spécifique par type de service
    case "$service_name" in
        "ssh"|"sshd")
            check_ssh_service
            ;;
        "cron"|"crond")
            check_cron_service
            ;;
        "rsyslog"|"syslog")
            check_rsyslog_service
            ;;
        "systemd-networkd"|"NetworkManager")
            check_network_service "$service_name"
            ;;
        "firewalld"|"ufw")
            check_firewall_service "$service_name"
            ;;
    esac
}

# === VÉRIFICATIONS SPÉCIALISÉES PAR SERVICE ===

check_ssh_service() {
    log_debug "Vérification spécialisée SSH"
    
    # Vérification du port d'écoute
    local ssh_port=$(ss -tlnp | grep ":22 " | wc -l)
    SERVICE_STATUS["ssh_listening"]="$([[ $ssh_port -gt 0 ]] && echo "yes" || echo "no")"
    
    # Test de connexion locale
    if command -v ssh >/dev/null 2>&1; then
        local connection_test=$(timeout 5 ssh -o ConnectTimeout=3 -o BatchMode=yes localhost exit 2>&1)
        if [[ $? -eq 0 ]] || [[ "$connection_test" =~ "Permission denied" ]]; then
            SERVICE_STATUS["ssh_connectable"]="yes"
        else
            SERVICE_STATUS["ssh_connectable"]="no"
            log_warning "SSH service not accepting connections: $connection_test"
        fi
    fi
    
    # Vérification du fichier de configuration
    local ssh_config="/etc/ssh/sshd_config"
    if [[ -r "$ssh_config" ]]; then
        # Vérification des paramètres de sécurité importants
        local permit_root=$(grep -i "^PermitRootLogin" "$ssh_config" | awk '{print $2}')
        local password_auth=$(grep -i "^PasswordAuthentication" "$ssh_config" | awk '{print $2}')
        
        SERVICE_STATUS["ssh_permit_root"]="${permit_root:-default}"
        SERVICE_STATUS["ssh_password_auth"]="${password_auth:-default}"
        
        if [[ "$permit_root" == "yes" ]]; then
            log_warning "SSH allows root login - security risk"
        fi
    fi
}

check_cron_service() {
    log_debug "Vérification spécialisée CRON"
    
    # Vérification des tâches cron actives
    local cron_jobs=0
    
    # Crontab système
    if [[ -r /etc/crontab ]]; then
        cron_jobs=$(grep -v '^#' /etc/crontab | grep -v '^$' | wc -l)
    fi
    
    # Répertoires cron
    for cron_dir in /etc/cron.d /etc/cron.daily /etc/cron.hourly /etc/cron.weekly /etc/cron.monthly; do
        if [[ -d "$cron_dir" ]]; then
            local dir_jobs=$(find "$cron_dir" -type f -executable | wc -l)
            cron_jobs=$((cron_jobs + dir_jobs))
        fi
    done
    
    SERVICE_STATUS["cron_jobs_count"]="$cron_jobs"
    
    # Vérification des logs cron récents
    if [[ -r /var/log/cron ]] || [[ -r /var/log/syslog ]]; then
        local recent_cron_activity=$(grep -c "CRON" /var/log/cron /var/log/syslog 2>/dev/null | tail -1)
        SERVICE_STATUS["cron_recent_activity"]="${recent_cron_activity##*:}"
    fi
    
    # Test d'écriture dans le spool cron
    local cron_spool="/var/spool/cron"
    if [[ -d "$cron_spool" ]]; then
        SERVICE_STATUS["cron_spool_writable"]="$([[ -w "$cron_spool" ]] && echo "yes" || echo "no")"
    fi
}

check_rsyslog_service() {
    log_debug "Vérification spécialisée rsyslog"
    
    # Vérification du port d'écoute syslog
    local syslog_port=$(ss -ulnp | grep ":514 " | wc -l)
    SERVICE_STATUS["rsyslog_listening"]="$([[ $syslog_port -gt 0 ]] && echo "yes" || echo "no")"
    
    # Vérification des fichiers de log
    local log_files=("/var/log/messages" "/var/log/syslog" "/var/log/auth.log")
    local accessible_logs=0
    
    for log_file in "${log_files[@]}"; do
        if [[ -r "$log_file" ]]; then
            ((accessible_logs++))
            
            # Vérification de l'activité récente (dernières 5 minutes)
            local recent_entries=$(find "$log_file" -newermt "5 minutes ago" -exec wc -l {} \; 2>/dev/null)
            if [[ -n "$recent_entries" && "$recent_entries" -gt 0 ]]; then
                SERVICE_STATUS["rsyslog_recent_activity"]="yes"
            fi
        fi
    done
    
    SERVICE_STATUS["rsyslog_accessible_logs"]="$accessible_logs"
    
    # Vérification de la configuration rsyslog
    local rsyslog_conf="/etc/rsyslog.conf"
    if [[ -r "$rsyslog_conf" ]]; then
        local config_errors=$(rsyslogd -N1 -f "$rsyslog_conf" 2>&1 | grep -i error | wc -l)
        SERVICE_STATUS["rsyslog_config_errors"]="$config_errors"
        
        if [[ $config_errors -gt 0 ]]; then
            log_warning "rsyslog configuration has $config_errors errors"
        fi
    fi
}

check_network_service() {
    local service_name="$1"
    log_debug "Vérification spécialisée service réseau: $service_name"
    
    # Vérification des interfaces réseau actives
    local active_interfaces=$(ip link show | grep "state UP" | wc -l)
    SERVICE_STATUS["${service_name}_active_interfaces"]="$active_interfaces"
    
    # Vérification de la connectivité de base
    local default_route=$(ip route | grep "default" | wc -l)
    SERVICE_STATUS["${service_name}_default_route"]="$([[ $default_route -gt 0 ]] && echo "yes" || echo "no")"
    
    # Test de résolution DNS
    if command -v nslookup >/dev/null 2>&1; then
        local dns_test=$(timeout 5 nslookup google.com 2>/dev/null | grep -c "Address:")
        SERVICE_STATUS["${service_name}_dns_working"]="$([[ $dns_test -gt 0 ]] && echo "yes" || echo "no")"
    fi
    
    # Spécifique à NetworkManager
    if [[ "$service_name" == "NetworkManager" ]] && command -v nmcli >/dev/null 2>&1; then
        local nm_connections=$(nmcli connection show --active | wc -l)
        SERVICE_STATUS["networkmanager_active_connections"]="$((nm_connections - 1))"  # -1 pour enlever l'en-tête
        
        local nm_devices=$(nmcli device status | grep -c "connected")
        SERVICE_STATUS["networkmanager_connected_devices"]="$nm_devices"
    fi
}

check_firewall_service() {
    local service_name="$1"
    log_debug "Vérification spécialisée firewall: $service_name"
    
    case "$service_name" in
        "firewalld")
            if command -v firewall-cmd >/dev/null 2>&1; then
                local firewall_state=$(firewall-cmd --state 2>/dev/null)
                SERVICE_STATUS["firewalld_state"]="$firewall_state"
                
                local active_zones=$(firewall-cmd --get-active-zones 2>/dev/null | grep -c "^[a-zA-Z]")
                SERVICE_STATUS["firewalld_active_zones"]="$active_zones"
            fi
            ;;
        "ufw")
            if command -v ufw >/dev/null 2>&1; then
                local ufw_status=$(ufw status | head -1 | awk '{print $2}')
                SERVICE_STATUS["ufw_status"]="$ufw_status"
                
                local ufw_rules=$(ufw status numbered | grep -c "^\[")
                SERVICE_STATUS["ufw_rules_count"]="$ufw_rules"
            fi
            ;;
    esac
}

# === REDÉMARRAGE DES SERVICES EN ÉCHEC ===

restart_failed_service() {
    local service_name="$1"
    local max_attempts="${SERVICE_RESTART_MAX_ATTEMPTS:-3}"
    local attempt_interval="${SERVICE_RESTART_INTERVAL:-30}"
    
    log_info "Tentative de redémarrage du service: $service_name"
    
    # Vérification du nombre de tentatives précédentes
    local current_attempts="${SERVICE_RESTART_ATTEMPTS[$service_name]:-0}"
    
    if [[ $current_attempts -ge $max_attempts ]]; then
        log_error "Service $service_name has reached maximum restart attempts ($max_attempts)"
        return 1
    fi
    
    # Incrémentation du compteur de tentatives
    SERVICE_RESTART_ATTEMPTS["$service_name"]=$((current_attempts + 1))
    
    # Sauvegarde de l'état avant redémarrage
    local pre_restart_status=$(check_single_service "$service_name")
    log_debug "Service $service_name status before restart: $pre_restart_status"
    
    # Tentative de redémarrage
    local restart_success=false
    
    if command -v systemctl >/dev/null 2>&1; then
        # Redémarrage via systemd
        log_debug "Restarting $service_name using systemctl"
        
        if systemctl restart "$service_name" 2>/dev/null; then
            restart_success=true
        else
            # En cas d'échec, essayer stop puis start
            log_debug "Direct restart failed, trying stop/start sequence"
            systemctl stop "$service_name" 2>/dev/null
            sleep 2
            systemctl start "$service_name" 2>/dev/null && restart_success=true
        fi
        
    elif command -v service >/dev/null 2>&1; then
        # Redémarrage via service (SysV)
        log_debug "Restarting $service_name using service command"
        service "$service_name" restart 2>/dev/null && restart_success=true
    fi
    
    # Attente et vérification
    sleep "$attempt_interval"
    
    local post_restart_status=$(check_single_service "$service_name")
    
    if $restart_success && [[ "$post_restart_status" == "active" ]]; then
        log_success "Service $service_name restarted successfully (attempt ${SERVICE_RESTART_ATTEMPTS[$service_name]})"
        
        # Vérification post-redémarrage
        check_service_details "$service_name"
        
        return 0
    else
        log_error "Failed to restart service $service_name (attempt ${SERVICE_RESTART_ATTEMPTS[$service_name]}/$max_attempts)"
        log_debug "Post-restart status: $post_restart_status"
        
        return 1
    fi
}

# === VÉRIFICATION DES LOGS DES SERVICES ===

check_service_logs() {
    local service_name="$1"
    local lines="${2:-50}"
    local time_period="${3:-1hour}"
    
    log_debug "Vérification des logs du service: $service_name"
    
    local log_entries=0
    local error_count=0
    local warning_count=0
    
    # Analyse via journalctl si disponible
    if command -v journalctl >/dev/null 2>&1; then
        # Comptage des entrées récentes
        log_entries=$(journalctl -u "$service_name" --since="$time_period" --no-pager | wc -l)
        
        # Comptage des erreurs
        error_count=$(journalctl -u "$service_name" --since="$time_period" --no-pager -p err | wc -l)
        
        # Comptage des avertissements
        warning_count=$(journalctl -u "$service_name" --since="$time_period" --no-pager -p warning | wc -l)
        
        # Récupération des dernières erreurs critiques
        local recent_errors=$(journalctl -u "$service_name" --since="$time_period" --no-pager -p err --no-hostname -o short-iso)
        
        if [[ -n "$recent_errors" ]]; then
            log_warning "Recent errors in $service_name logs:"
            echo "$recent_errors" | tail -5 | while read -r line; do
                log_warning "  $line"
            done
        fi
    fi
    
    # Stockage des métriques
    SERVICE_STATUS["${service_name}_log_entries"]="$log_entries"
    SERVICE_STATUS["${service_name}_log_errors"]="$error_count"
    SERVICE_STATUS["${service_name}_log_warnings"]="$warning_count"
    
    # Évaluation des logs
    if [[ $error_count -gt 0 ]]; then
        log_error "Service $service_name has $error_count errors in recent logs"
        return 1
    elif [[ $warning_count -gt 5 ]]; then  # Seuil arbitraire
        log_warning "Service $service_name has $warning_count warnings in recent logs"
        return 1
    else
        log_debug "Service $service_name logs are clean (${log_entries} entries, ${warning_count} warnings)"
        return 0
    fi
}

# === VALIDATION DE LA CONFIGURATION DES SERVICES ===

validate_service_config() {
    local service_name="$1"
    
    log_debug "Validation de la configuration du service: $service_name"
    
    local config_valid=true
    local config_file=""
    
    # Identification du fichier de configuration principal
    case "$service_name" in
        "ssh"|"sshd")
            config_file="/etc/ssh/sshd_config"
            ;;
        "rsyslog")
            config_file="/etc/rsyslog.conf"
            ;;
        "nginx")
            config_file="/etc/nginx/nginx.conf"
            ;;
        "apache2"|"httpd")
            config_file="/etc/httpd/conf/httpd.conf"
            [[ ! -f "$config_file" ]] && config_file="/etc/apache2/apache2.conf"
            ;;
    esac
    
    if [[ -n "$config_file" && -f "$config_file" ]]; then
        # Vérification de la syntaxe selon le service
        case "$service_name" in
            "ssh"|"sshd")
                if command -v sshd >/dev/null 2>&1; then
                    local syntax_check=$(sshd -t 2>&1)
                    if [[ $? -ne 0 ]]; then
                        log_error "SSH configuration syntax error: $syntax_check"
                        config_valid=false
                    fi
                fi
                ;;
            "nginx")
                if command -v nginx >/dev/null 2>&1; then
                    local syntax_check=$(nginx -t 2>&1)
                    if [[ $? -ne 0 ]]; then
                        log_error "Nginx configuration syntax error: $syntax_check"
                        config_valid=false
                    fi
                fi
                ;;
            "rsyslog")
                if command -v rsyslogd >/dev/null 2>&1; then
                    local syntax_check=$(rsyslogd -N1 2>&1)
                    if [[ $? -ne 0 ]]; then
                        log_error "Rsyslog configuration syntax error: $syntax_check"
                        config_valid=false
                    fi
                fi
                ;;
        esac
        
        # Vérifications de sécurité génériques
        local permissions=$(stat -c "%a" "$config_file" 2>/dev/null)
        if [[ "$permissions" =~ [2-7][2-7][2-7] ]]; then
            log_warning "Configuration file $config_file has overly permissive permissions: $permissions"
        fi
        
        SERVICE_STATUS["${service_name}_config_file"]="$config_file"
        SERVICE_STATUS["${service_name}_config_valid"]="$($config_valid && echo "yes" || echo "no")"
        SERVICE_STATUS["${service_name}_config_permissions"]="$permissions"
    else
        log_debug "No standard configuration file found for $service_name"
        SERVICE_STATUS["${service_name}_config_file"]="not_found"
    fi
    
    $config_valid && return 0 || return 1
}

# === FONCTION PRINCIPALE DE VÉRIFICATION DES SERVICES ===

run_service_monitoring() {
    log_info "Début du monitoring des services"
    
    local start_time=$(date +%s.%N)
    
    # Réinitialisation des données
    SERVICE_STATUS=()
    SERVICE_METRICS=()
    FAILED_SERVICES=()
    
    # Vérification des services critiques
    local services_status
    check_critical_services
    services_status=$?
    
    # Vérification des logs pour chaque service
    for service in "${CRITICAL_SERVICES[@]:-"ssh" "cron" "rsyslog" "systemd-networkd"}"; do
        check_service_logs "$service" 100 "1hour"
        validate_service_config "$service"
    done
    
    # Tentative de redémarrage des services en échec
    if [[ ${#FAILED_SERVICES[@]} -gt 0 ]]; then
        log_warning "Attempting to restart ${#FAILED_SERVICES[@]} failed services"
        
        for service in "${!FAILED_SERVICES[@]}"; do
            if [[ "${SERVICE_STATUS[${service}_auto_restart]:-true}" == "true" ]]; then
                restart_failed_service "$service"
            else
                log_info "Auto-restart disabled for service: $service"
            fi
        done
        
        # Re-vérification après tentatives de redémarrage
        log_info "Re-checking services after restart attempts"
        check_critical_services
    fi
    
    # Calcul du temps d'exécution
    local end_time=$(date +%s.%N)
    local duration=$(echo "$end_time - $start_time" | bc -l 2>/dev/null || echo "0")
    local duration_ms=$(echo "$duration * 1000" | bc -l 2>/dev/null || echo "0")
    
    log_performance "Service_Monitoring" "${duration_ms%.*}" "ms"
    
    # Résumé des résultats
    local failed_count=${SERVICE_METRICS[failed_services]:-0}
    local degraded_count=${SERVICE_METRICS[degraded_services]:-0}
    local total_services=${SERVICE_METRICS[total_services]:-0}
    
    if [[ $failed_count -gt 0 ]]; then
        log_error "Service monitoring completed with $failed_count failed services out of $total_services"
        return 2
    elif [[ $degraded_count -gt 0 ]]; then
        log_warning "Service monitoring completed with $degraded_count degraded services out of $total_services"
        return 1
    else
        log_success "Service monitoring completed successfully - all $total_services services healthy"
        return 0
    fi
}

# === FONCTIONS D'ACCÈS AUX DONNÉES ===

get_service_status() {
    local service_name="$1"
    echo "${SERVICE_STATUS[$service_name]:-unknown}"
}

get_service_metric() {
    local metric_name="$1"
    echo "${SERVICE_METRICS[$metric_name]:-0}"
}

get_failed_services() {
    for service in "${!FAILED_SERVICES[@]}"; do
        echo "$service:${FAILED_SERVICES[$service]}"
    done
}

get_all_service_status() {
    for key in "${!SERVICE_STATUS[@]}"; do
        echo "$key=${SERVICE_STATUS[$key]}"
    done
}

# === FONCTIONS DE MAINTENANCE ===

enable_service() {
    local service_name="$1"
    
    if command -v systemctl >/dev/null 2>&1; then
        if systemctl enable "$service_name" 2>/dev/null; then
            log_success "Service $service_name enabled for auto-start"
            return 0
        else
            log_error "Failed to enable service $service_name"
            return 1
        fi
    else
        log_warning "Cannot enable service $service_name - systemctl not available"
        return 1
    fi
}

disable_service() {
    local service_name="$1"
    
    if command -v systemctl >/dev/null 2>&1; then
        if systemctl disable "$service_name" 2>/dev/null; then
            log_success "Service $service_name disabled from auto-start"
            return 0
        else
            log_error "Failed to disable service $service_name"
            return 1
        fi
    else
        log_warning "Cannot disable service $service_name - systemctl not available"
        return 1
    fi
}

# === INITIALISATION ===

# Chargement de la configuration si pas déjà fait
if [[ -z "${CRITICAL_SERVICES:-}" ]]; then
    local config_dir="$(dirname "$SCRIPT_DIR")/config"
    [[ -f "$config_dir/settings.conf" ]] && source "$config_dir/settings.conf"
    [[ -f "$config_dir/thresholds.conf" ]] && source "$config_dir/thresholds.conf"
fi

log_debug "Module service_checker.sh chargé"