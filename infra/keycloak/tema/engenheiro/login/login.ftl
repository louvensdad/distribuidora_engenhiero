<#-- Tela de entrada da Distribuidora: "Entrar com Google" em cima (quando configurado) e usuário/senha embaixo. -->
<#-- Mesmos campos e ações do keycloak.v2 (username, password, credentialId) — só a ordem e o visual mudam.    -->
<#import "template.ftl" as layout>
<#import "field.ftl" as field>
<#import "buttons.ftl" as buttons>
<#import "passkeys.ftl" as passkeys>
<@layout.registrationLayout displayMessage=!messagesPerField.existsError('username','password') displayInfo=false; section>
    <#if section = "header">
        ${msg("loginAccountTitle")}
    <#elseif section = "form">
        <#if social.providers?? && social.providers?has_content>
            <ul id="kc-social-providers" class="eng-social">
                <#list social.providers as p>
                    <li>
                        <a data-once-link id="social-${p.alias}" class="eng-social-botao" href="${p.loginUrl}">
                            <#if p.providerId == "google">
                                <img src="${url.resourcesPath}/img/social/google.svg" aria-hidden="true" alt="">
                            </#if>
                            <span>${msg("signInWithProvider", p.displayName!)}</span>
                        </a>
                    </li>
                </#list>
            </ul>
            <#if realm.password><p class="eng-ou"><span>${msg("orLabel")}</span></p></#if>
        </#if>
        <div id="kc-form">
          <div id="kc-form-wrapper">
            <#if realm.password>
                <form id="kc-form-login" class="${properties.kcFormClass!}" onsubmit="login.disabled = true; return true;" action="${url.loginAction}" method="post" novalidate="novalidate">
                    <#if !usernameHidden??>
                        <@field.input name="username" label=msg("username") error=messagesPerField.getFirstError('username','password')
                            autofocus=!(social.providers?? && social.providers?has_content) autocomplete="username" value=login.username!'' />
                    </#if>
                    <@field.password name="password" label=msg("password") error="" forgotPassword=realm.resetPasswordAllowed autofocus=usernameHidden?? autocomplete="current-password">
                        <#if realm.rememberMe && !usernameHidden??>
                            <@field.checkbox name="rememberMe" label=msg("rememberMe") value=login.rememberMe?? />
                        </#if>
                    </@field.password>
                    <input type="hidden" id="id-hidden-input" name="credentialId" <#if auth.selectedCredential?has_content>value="${auth.selectedCredential}"</#if>/>
                    <@buttons.loginButton />
                </form>
            </#if>
          </div>
        </div>
        <@passkeys.conditionalUIData />
    </#if>
</@layout.registrationLayout>
