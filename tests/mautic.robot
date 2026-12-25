*** Settings ***
Library    SSHLibrary

*** Variables ***
${HOST}            mautic.example.org
${SCENARIO}        install
${GENFORGE_URL}    https://forge.genius.ke/ns8/updates/

*** Keywords ***
App answers
    ${rc} =    Execute Command    bash -c 'for i in $(seq 1 120); do curl -k -s -o /dev/null -f --resolve ${HOST}:443:127.0.0.1 https://${HOST}/ && exit 0; sleep 5; done; exit 1'
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0

Mautic image
    ${output}  ${rc} =    Execute Command    runagent -m ${module_id} printenv MAUTIC_IMAGE
    ...    return_rc=True
    Should Be Equal As Integers    ${rc}  0
    RETURN    ${output}

Create database marker
    # A table outside Mautic's schema: it must survive the doctrine migrations.
    ${output}  ${rc} =    Execute Command    runagent -m ${module_id} podman exec mariadb-app sh -c 'mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" "$MARIADB_DATABASE" -e "CREATE TABLE IF NOT EXISTS ci_update_marker (id INT PRIMARY KEY); INSERT IGNORE INTO ci_update_marker VALUES (42);"'
    ...    return_rc=True
    Should Be Equal As Integers    ${rc}  0    ${output}

Database marker count
    ${output}  ${rc} =    Execute Command    runagent -m ${module_id} podman exec mariadb-app sh -c 'mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" "$MARIADB_DATABASE" -N -e "SELECT COUNT(*) FROM ci_update_marker WHERE id=42"'
    ...    return_rc=True
    Should Be Equal As Integers    ${rc}  0    ${output}
    RETURN    ${output}

Write config marker
    ${output}  ${rc} =    Execute Command    runagent -m ${module_id} podman exec mautic-app sh -c 'echo ci-update-marker > /var/www/html/config/ci-update.txt'
    ...    return_rc=True
    Should Be Equal As Integers    ${rc}  0    ${output}

Install Mautic
    ${output}  ${rc} =    Execute Command    runagent -m ${module_id} podman exec mautic-app sh -c 'php /var/www/html/bin/console mautic:install --no-interaction --force --db_driver=pdo_mysql --db_host="$MAUTIC_DB_HOST" --db_port="$MAUTIC_DB_PORT" --db_name="$MAUTIC_DB_DATABASE" --db_user="$MAUTIC_DB_USER" --db_password="$MAUTIC_DB_PASSWORD" --admin_firstname=CI --admin_lastname=CI --admin_username=ciadmin --admin_email=ci@example.org --admin_password="CiUpdate123!" https://${HOST}'
    ...    return_rc=True
    Should Be Equal As Integers    ${rc}  0    ${output}
    Should Contain    ${output}    Install complete

Migration count
    ${output}  ${rc} =    Execute Command    runagent -m ${module_id} podman exec mariadb-app sh -c 'mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" "$MARIADB_DATABASE" -N -e "SELECT COUNT(*) FROM migrations"'
    ...    return_rc=True
    IF    ${rc} != 0
        RETURN    0
    END
    RETURN    ${output}

*** Test Cases ***
Check if mautic is installed correctly
    IF    '${SCENARIO}' == 'update'
        # Start from the stable Mautic 6 release published in GenForge.
        ${output}  ${rc} =    Execute Command    api-cli run add-repository --data '{"name":"genforge","url":"${GENFORGE_URL}","status":true}'
        ...    return_rc=True
        Should Be Equal As Integers    ${rc}  0    ${output}
        ${image} =    Set Variable    mautic
    ELSE
        ${image} =    Set Variable    ${IMAGE_URL}
    END
    ${output}  ${rc} =    Execute Command    add-module ${image} 1
    ...    return_rc=True
    Should Be Equal As Integers    ${rc}  0    ${output}
    &{output} =    Evaluate    ${output}
    Set Suite Variable    ${module_id}    ${output.module_id}

Check if mautic can be configured
    ${rc} =    Execute Command    api-cli run module/${module_id}/configure-module --data '{"host":"${HOST}","http2https":true,"lets_encrypt":false}'
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0

Check if mautic works as expected
    App answers

Prepare Mautic 6 data before the update
    Skip If    '${SCENARIO}' != 'update'    scenario is ${SCENARIO}, nothing to update
    ${image} =    Mautic image
    Should Contain    ${image}    6.
    Install Mautic
    Create database marker
    Write config marker
    # Mautic 6 does not create the Doctrine migration metadata table; the
    # Mautic 7 entrypoint creates and fills it on first boot.
    ${count} =    Migration count
    Set Suite Variable    ${migrations_before}    ${count}

Update mautic to the image under test
    Skip If    '${SCENARIO}' != 'update'    scenario is ${SCENARIO}, nothing to update
    ${output}  ${rc} =    Execute Command    api-cli run update-module --data '{"force":true,"module_url":"${IMAGE_URL}","instances":["${module_id}"]}'
    ...    return_rc=True
    Should Be Equal As Integers    ${rc}  0    ${output}
    ${image} =    Mautic image
    Should Contain    ${image}    7.
    Wait Until Keyword Succeeds    20 min    10 sec    App answers

Check data survives the Mautic 7 update
    Skip If    '${SCENARIO}' != 'update'    scenario is ${SCENARIO}, nothing to update
    ${count} =    Database marker count
    Should Be Equal    ${count}    1
    ${migrations_after} =    Migration count
    Should Be True    int(${migrations_after}) > int(${migrations_before})    Mautic 7 migrations did not advance (before=${migrations_before}, after=${migrations_after})
    ${output}  ${rc} =    Execute Command    runagent -m ${module_id} podman exec mautic-app cat /var/www/html/config/ci-update.txt
    ...    return_rc=True
    Should Be Equal As Integers    ${rc}  0    ${output}
    Should Be Equal    ${output}    ci-update-marker

Check if mautic is removed correctly
    ${rc} =    Execute Command    remove-module --no-preserve ${module_id}
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0
