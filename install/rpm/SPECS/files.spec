%files
%attr(744, root, root) %{_bindir}/%{product}-configuration

%files api
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/studio/ASC.Web.Api/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-api.service
%dir %{buildpath}/studio/

%files api-system
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/services/ASC.ApiSystem/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-api-system.service
%dir %attr(755, root, root) %{buildpath}/services/

%files backup
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/services/ASC.Data.Backup/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-backup.service
%dir %attr(755, root, root) %{buildpath}/services/

%files common
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%config %attr(640, root, %{package_sysname}) %{_sysconfdir}/%{package_sysname}/%{product}/*.*
%dir %attr(750, root, %{package_sysname}) %{_sysconfdir}/%{package_sysname}/%{product}/document-formats/
%config %attr(640, root, %{package_sysname}) %{_sysconfdir}/%{package_sysname}/%{product}/document-formats/onlyoffice-docs-formats.json
%license %{_datadir}/licenses/%{name}/LICENSE
%license %{_datadir}/licenses/%{name}/LICENSE-CC-BY-SA
%{_var}/log/%{package_sysname}/%{product}/
%dir %attr(755, root, root) %{_sysconfdir}/%{package_sysname}/
%dir %attr(750, root, %{package_sysname}) %{_sysconfdir}/%{package_sysname}/%{product}/
%dir %attr(700, root, root) %{_sysconfdir}/%{package_sysname}/%{product}/.private/
%dir %attr(755, root, root) %{_var}/log/%{package_sysname}/

%files files-worker
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/products/ASC.Files/service/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-files-worker.service
%dir %{buildpath}/products/
%dir %{buildpath}/products/ASC.Files/

%files notify
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/services/ASC.Notify/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-notify.service
%dir %attr(755, root, root) %{buildpath}/services/

%files files
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/products/ASC.Files/server/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-files.service
%dir %{buildpath}/products/
%dir %{buildpath}/products/ASC.Files/

%files proxy
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%config %attr(644, root, root) %{_sysconfdir}/openresty/includes/*.*
%config %attr(644, root, root) %{_sysconfdir}/openresty/conf.d/*
%exclude %{_sysconfdir}/openresty/conf.d/onlyoffice-meet.conf
%config %attr(644, root, root) %{_sysconfdir}/openresty/html/*
%attr(744, root, root) %{_bindir}/%{product}-ssl-setup
%config %attr(640, root, %{package_sysname}) %{_sysconfdir}/%{package_sysname}/%{product}/openresty/nginx.conf.template
%dir %attr(755, root, root) %{_sysconfdir}/%{package_sysname}/
%dir %attr(750, root, %{package_sysname}) %{_sysconfdir}/%{package_sysname}/%{product}/
%dir %attr(750, root, %{package_sysname}) %{_sysconfdir}/%{package_sysname}/%{product}/openresty/
%{buildpath}/public/
%{buildpath}/client/

%files studio-notify
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/services/ASC.Studio.Notify/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-studio-notify.service
%dir %attr(755, root, root) %{buildpath}/services/

%files people-server
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/products/ASC.People/server/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-people-server.service
%dir %{buildpath}/products/
%dir %{buildpath}/products/ASC.People/

%files chat
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%attr(-, root, root) %{buildpath}/services/Chat/
%dir %attr(755, root, root) %{_sysconfdir}/openresty/includes/services/
%config %attr(644, root, root) %{_sysconfdir}/openresty/includes/services/*-chat.*
%attr(644, root, root) /usr/lib/systemd/system/%{product}-chat.service
%dir %attr(755, root, root) %{buildpath}/services/

%files meet
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%attr(-, root, root) %{buildpath}/services/Meet/
%dir %attr(755, root, root) %{_sysconfdir}/openresty/includes/services/
%config %attr(644, root, root) %{_sysconfdir}/openresty/includes/services/*-meet.*
%config %attr(644, root, root) %{_sysconfdir}/openresty/conf.d/onlyoffice-meet.conf
%dir %attr(755, root, root) %{_sysconfdir}/openresty/includes/meet/
%config %attr(644, root, root) %{_sysconfdir}/openresty/includes/meet/*
%attr(644, root, root) /usr/lib/systemd/system/%{product}-meet-*.service
%dir %attr(755, root, root) %{buildpath}/services/

%files ai-chat
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/services/ASC.AI.Chat/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-ai-chat.service
%dir %attr(755, root, root) %{buildpath}/services/

%files studio
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/studio/ASC.Web.Studio/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-studio.service
%dir %{buildpath}/studio/

%files ssoauth
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/services/ASC.SsoAuth/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-ssoauth.service
%dir %attr(755, root, root) %{buildpath}/services/

%files identity-api
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/services/ASC.Identity.Registration
%attr(644, root, root) /usr/lib/systemd/system/%{product}-identity-api.service
%dir %attr(755, root, root) %{buildpath}/services/

%files identity-authorization
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/services/ASC.Identity.Authorization
%attr(644, root, root) /usr/lib/systemd/system/%{product}-identity-authorization.service
%dir %attr(755, root, root) %{buildpath}/services/

%files clear-events
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/services/ASC.ClearEvents/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-clear-events.service
%dir %attr(755, root, root) %{buildpath}/services/

%files backup-worker
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/services/ASC.Data.Backup.Worker/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-backup-worker.service
%dir %attr(755, root, root) %{buildpath}/services/

%files doceditor
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/products/ASC.Files/editor/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-doceditor.service
%dir %{buildpath}/products/
%dir %{buildpath}/products/ASC.Files/

%files migration-runner
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/services/ASC.Migration.Runner/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-migration-runner.service
%dir %attr(755, root, root) %{buildpath}/services/

%files login
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/products/ASC.Login/login
%attr(644, root, root) /usr/lib/systemd/system/%{product}-login.service
%dir %{buildpath}/products/
%dir %{buildpath}/products/ASC.Login/

%files healthchecks
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/services/ASC.Web.HealthChecks.UI
%attr(644, root, root) /usr/lib/systemd/system/%{product}-healthchecks.service
%dir %attr(755, root, root) %{buildpath}/services/

%files plugins
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{_var}/www/%{package_sysname}/Data/Studio/webplugins/
%dir %{_var}/www/%{package_sysname}/Data/
%dir %{_var}/www/%{package_sysname}/Data/Studio/

%files sdk
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/products/ASC.Sdk/sdk/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-sdk.service
%dir %{buildpath}/products/
%dir %{buildpath}/products/ASC.Sdk/

%files management
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/products/ASC.Management/management/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-management.service
%dir %{buildpath}/products/
%dir %{buildpath}/products/ASC.Management/

%files telegram
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/services/ASC.TelegramService/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-telegram.service
%dir %attr(755, root, root) %{buildpath}/services/

%files ai
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/products/ASC.AI/server/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-ai.service
%dir %{buildpath}/products/
%dir %{buildpath}/products/ASC.AI/

%files ai-worker
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/products/ASC.AI/service/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-ai-worker.service
%dir %{buildpath}/products/
%dir %{buildpath}/products/ASC.AI/

%files mcp
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/products/ASC.AI/mcp/
%attr(644, root, root) /usr/lib/systemd/system/%{product}-mcp.service
%dir %{buildpath}/products/
%dir %{buildpath}/products/ASC.AI/

%files dotnet-store
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/dotnetstore/

%files node-modules
%defattr(-, %{package_sysname}, %{package_sysname}, -)
%{buildpath}/node_modules/
