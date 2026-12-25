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
    Create database marker
    Write config marker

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
    ${output}  ${rc} =    Execute Command    runagent -m ${module_id} podman exec mautic-app cat /var/www/html/config/ci-update.txt
    ...    return_rc=True
    Should Be Equal As Integers    ${rc}  0    ${output}
    Should Be Equal    ${output}    ci-update-marker

Check if mautic is removed correctly
    ${rc} =    Execute Command    remove-module --no-preserve ${module_id}
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0
