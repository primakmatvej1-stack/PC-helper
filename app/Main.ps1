#Requires -Version 5.1
# Main.ps1 — Современный HUD-интерфейс PC-Helper (WPF) с боковой навигацией,
# живыми карточками железа, доскональной проверкой и максимальной прокачкой FPS в 1 клик.

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms

$script:AppDir     = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:RootDir    = Split-Path -Parent $script:AppDir
$script:ReportsDir = Join-Path $script:RootDir 'reports'

if (-not (Test-Path -LiteralPath $script:ReportsDir)) {
    New-Item -Path $script:ReportsDir -ItemType Directory -Force | Out-Null
}

. (Join-Path $script:AppDir 'Diagnostics.ps1')
. (Join-Path $script:AppDir 'Optimizer.ps1')
. (Join-Path $script:AppDir 'StartupManager.ps1')
. (Join-Path $script:AppDir 'MinerRemover.ps1')
. (Join-Path $script:AppDir 'GtaBooster.ps1')
. (Join-Path $script:AppDir 'Dl2Booster.ps1')
. (Join-Path $script:AppDir 'RamCleaner.ps1')
. (Join-Path $script:AppDir 'AutoGameMode.ps1')
. (Join-Path $script:AppDir 'Updater.ps1')
. (Join-Path $script:AppDir 'GameProfiles.ps1')
. (Join-Path $script:AppDir 'DownloadGuard.ps1')
. (Join-Path $script:AppDir 'ComfortTweaks.ps1')

$script:LastReportPath = $null
$script:LastReportText = $null
$script:IsBusy         = $false

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="PC-Helper — Проверка и максимум FPS"
        Height="700" Width="1060"
        WindowStartupLocation="CenterScreen"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ResizeMode="CanMinimize"
        FontFamily="Segoe UI" FontSize="13" Foreground="#F1F5F9">

    <Window.Resources>
        <!-- Кастомный тонкий тёмный ScrollBar -->
        <Style TargetType="ScrollBar">
            <Setter Property="Width" Value="8"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ScrollBar">
                        <Grid Background="Transparent">
                            <Track x:Name="PART_Track" IsDirectionReversed="True">
                                <Track.Thumb>
                                    <Thumb>
                                        <Thumb.Template>
                                            <ControlTemplate TargetType="Thumb">
                                                <Border Background="#2D3A50" CornerRadius="4" Margin="1"/>
                                            </ControlTemplate>
                                        </Thumb.Template>
                                    </Thumb>
                                </Track.Thumb>
                            </Track>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Главная изумрудная кнопка с градиентом -->
        <Style x:Key="HeroButton" TargetType="Button">
            <Setter Property="Foreground" Value="#041A10"/>
            <Setter Property="FontWeight" Value="Bold"/>
            <Setter Property="FontSize" Value="15"/>
            <Setter Property="Padding" Value="24,14"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" CornerRadius="12" Padding="{TemplateBinding Padding}">
                            <Border.Background>
                                <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                    <GradientStop Color="#10B981" Offset="0"/>
                                    <GradientStop Color="#22C55E" Offset="1"/>
                                </LinearGradientBrush>
                            </Border.Background>
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.92"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Background" Value="#253042"/>
                                <Setter Property="Foreground" Value="#64748B"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Красная кнопка удаления найденного майнера -->
        <Style x:Key="DangerButton" TargetType="Button">
            <Setter Property="Foreground" Value="#FFFFFF"/>
            <Setter Property="FontWeight" Value="Bold"/>
            <Setter Property="FontSize" Value="14"/>
            <Setter Property="Padding" Value="20,12"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" CornerRadius="10" Padding="{TemplateBinding Padding}">
                            <Border.Background>
                                <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                    <GradientStop Color="#DC2626" Offset="0"/>
                                    <GradientStop Color="#EF4444" Offset="1"/>
                                </LinearGradientBrush>
                            </Border.Background>
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.9"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Background" Value="#253042"/>
                                <Setter Property="Foreground" Value="#64748B"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Синяя акцентная кнопка -->
        <Style x:Key="AccentButton" TargetType="Button">
            <Setter Property="Foreground" Value="#FFFFFF"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Padding" Value="16,9"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" CornerRadius="9" Padding="{TemplateBinding Padding}">
                            <Border.Background>
                                <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                    <GradientStop Color="#2563EB" Offset="0"/>
                                    <GradientStop Color="#3B82F6" Offset="1"/>
                                </LinearGradientBrush>
                            </Border.Background>
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.9"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Background" Value="#253042"/>
                                <Setter Property="Foreground" Value="#64748B"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Спокойная кнопка -->
        <Style x:Key="GhostButton" TargetType="Button">
            <Setter Property="Background" Value="#1B2333"/>
            <Setter Property="Foreground" Value="#E2E8F0"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="Padding" Value="14,8"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="BorderBrush" Value="#2D3A50"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="9" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#253046"/>
                                <Setter TargetName="Bd" Property="BorderBrush" Value="#3E506E"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Кнопка бокового меню -->
        <Style x:Key="NavButton" TargetType="Button">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="#94A3B8"/>
            <Setter Property="FontSize" Value="13.5"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Padding" Value="14,11"/>
            <Setter Property="Margin" Value="0,2"/>
            <Setter Property="HorizontalContentAlignment" Value="Left"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="10" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Left" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#1A2233"/>
                                <Setter Property="Foreground" Value="#F8FAFC"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Кнопки управления окном (Свернуть / Закрыть) -->
        <Style x:Key="WinCtrlBtn" TargetType="Button">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="#94A3B8"/>
            <Setter Property="Width" Value="36"/>
            <Setter Property="Height" Value="30"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="6">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#253046"/>
                                <Setter Property="Foreground" Value="#FFFFFF"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Современный CheckBox -->
        <Style TargetType="CheckBox">
            <Setter Property="Foreground" Value="#E2E8F0"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Margin" Value="0,6,0,6"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <Border x:Name="Box" Width="18" Height="18" CornerRadius="5" Background="#0F1520"
                                    BorderBrush="#3B4B66" BorderThickness="1.5" Margin="0,0,10,0" VerticalAlignment="Center">
                                <TextBlock x:Name="Mark" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11"
                                           Foreground="#041A10" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
                            </Border>
                            <ContentPresenter VerticalAlignment="Center"/>
                        </StackPanel>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="Box" Property="Background" Value="#10B981"/>
                                <Setter TargetName="Box" Property="BorderBrush" Value="#10B981"/>
                                <Setter TargetName="Mark" Property="Visibility" Value="Visible"/>
                            </Trigger>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Box" Property="BorderBrush" Value="#34D399"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Заголовки таблиц -->
        <Style TargetType="GridViewColumnHeader">
            <Setter Property="Background" Value="#161D2B"/>
            <Setter Property="Foreground" Value="#94A3B8"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="Padding" Value="10,7"/>
            <Setter Property="BorderBrush" Value="#243044"/>
            <Setter Property="BorderThickness" Value="0,0,1,1"/>
            <Setter Property="HorizontalContentAlignment" Value="Left"/>
        </Style>
    </Window.Resources>

    <!-- Внешний отступ под мягкую тень окна -->
    <Grid Margin="10">
        <Border Background="#0C1017" BorderBrush="#243044" BorderThickness="1" CornerRadius="16">
            <Border.Effect>
                <DropShadowEffect BlurRadius="22" ShadowDepth="0" Opacity="0.6" Color="#000000"/>
            </Border.Effect>

            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="232"/>
                    <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>

                <!-- ЛЕВЫЙ САЙДБАР (НАВИГАЦИЯ HUD) -->
                <Border Grid.Column="0" Background="#101520" BorderBrush="#1E293B" BorderThickness="0,0,1,0" CornerRadius="16,0,0,16">
                    <Grid Margin="14,16,14,14">
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                            <RowDefinition Height="Auto"/>
                        </Grid.RowDefinitions>

                        <!-- Логотип -->
                        <StackPanel Grid.Row="0" Orientation="Horizontal" Margin="4,0,0,22">
                            <Border Width="38" Height="38" CornerRadius="10">
                                <Border.Background>
                                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                        <GradientStop Color="#10B981" Offset="0"/>
                                        <GradientStop Color="#3B82F6" Offset="1"/>
                                    </LinearGradientBrush>
                                </Border.Background>
                                <TextBlock Text="&#xE945;" FontFamily="Segoe MDL2 Assets" FontSize="19" Foreground="#041A10"
                                           HorizontalAlignment="Center" VerticalAlignment="Center" FontWeight="Bold"/>
                            </Border>
                            <StackPanel Margin="11,0,0,0" VerticalAlignment="Center">
                                <TextBlock Text="PC-HELPER" FontSize="16" FontWeight="Bold" Foreground="#F8FAFC"/>
                                <TextBlock Text="FPS MAX &amp; SHIELD" FontSize="10.5" Foreground="#10B981" FontWeight="Bold"/>
                            </StackPanel>
                        </StackPanel>

                        <!-- Пункты меню -->
                        <StackPanel Grid.Row="1">
                            <TextBlock Text="МЕНЮ" FontSize="10.5" FontWeight="Bold" Foreground="#475569" Margin="10,0,0,6"/>

                            <Button x:Name="NavHome" Style="{StaticResource NavButton}">
                                <StackPanel Orientation="Horizontal">
                                    <TextBlock Text="&#xE945;" FontFamily="Segoe MDL2 Assets" FontSize="15" Margin="0,0,10,0" VerticalAlignment="Center"/>
                                    <TextBlock Text="Главная (1 клик)" VerticalAlignment="Center"/>
                                </StackPanel>
                            </Button>

                            <Button x:Name="NavGames" Style="{StaticResource NavButton}">
                                <StackPanel Orientation="Horizontal">
                                    <TextBlock Text="&#xE7FC;" FontFamily="Segoe MDL2 Assets" FontSize="15" Margin="0,0,10,0" VerticalAlignment="Center"/>
                                    <TextBlock Text="Игры и профили" VerticalAlignment="Center"/>
                                </StackPanel>
                            </Button>

                            <Button x:Name="NavFps" Style="{StaticResource NavButton}">
                                <StackPanel Orientation="Horizontal">
                                    <TextBlock Text="&#xEC4A;" FontFamily="Segoe MDL2 Assets" FontSize="15" Margin="0,0,10,0" VerticalAlignment="Center"/>
                                    <TextBlock Text="Прокачка FPS" VerticalAlignment="Center"/>
                                </StackPanel>
                            </Button>

                            <Button x:Name="NavDiag" Style="{StaticResource NavButton}">
                                <StackPanel Orientation="Horizontal">
                                    <TextBlock Text="&#xEA18;" FontFamily="Segoe MDL2 Assets" FontSize="15" Margin="0,0,10,0" VerticalAlignment="Center"/>
                                    <TextBlock Text="Диагностика угроз" VerticalAlignment="Center"/>
                                </StackPanel>
                            </Button>

                            <Button x:Name="NavClean" Style="{StaticResource NavButton}">
                                <StackPanel Orientation="Horizontal">
                                    <TextBlock Text="&#xE74D;" FontFamily="Segoe MDL2 Assets" FontSize="15" Margin="0,0,10,0" VerticalAlignment="Center"/>
                                    <TextBlock Text="Очистка мусора" VerticalAlignment="Center"/>
                                </StackPanel>
                            </Button>

                            <Button x:Name="NavStartup" Style="{StaticResource NavButton}">
                                <StackPanel Orientation="Horizontal">
                                    <TextBlock Text="&#xE7E8;" FontFamily="Segoe MDL2 Assets" FontSize="15" Margin="0,0,10,0" VerticalAlignment="Center"/>
                                    <TextBlock Text="Автозагрузка и ОЗУ" VerticalAlignment="Center"/>
                                </StackPanel>
                            </Button>

                            <Button x:Name="NavAv" Style="{StaticResource NavButton}">
                                <StackPanel Orientation="Horizontal">
                                    <TextBlock Text="&#xE83D;" FontFamily="Segoe MDL2 Assets" FontSize="15" Margin="0,0,10,0" VerticalAlignment="Center"/>
                                    <TextBlock Text="Антивирусы (Профи)" VerticalAlignment="Center"/>
                                </StackPanel>
                            </Button>
                        </StackPanel>

                        <!-- Нижний блок: кнопка обновления + статус прав -->
                        <StackPanel Grid.Row="2">
                            <Button x:Name="BtnCheckUpdate" Style="{StaticResource GhostButton}" Margin="0,0,0,8" Padding="10,8" FontSize="12">
                                <StackPanel Orientation="Horizontal">
                                    <TextBlock Text="&#xE895;" FontFamily="Segoe MDL2 Assets" FontSize="13" Margin="0,0,8,0" Foreground="#38BDF8" VerticalAlignment="Center"/>
                                    <TextBlock Text="Обновить PC-Helper" VerticalAlignment="Center"/>
                                </StackPanel>
                            </Button>
                            <Border Background="#151C2B" BorderBrush="#233046" BorderThickness="1" CornerRadius="10" Padding="11,9">
                                <StackPanel>
                                    <TextBlock x:Name="TxtAdminBadge" Text="Права администратора: ОК" FontSize="11.5" FontWeight="SemiBold" Foreground="#10B981"/>
                                    <TextBlock x:Name="TxtVersionLabel" Text="v6.2 • Авто-игровой режим" FontSize="10.5" Foreground="#64748B" Margin="0,3,0,0"/>
                                </StackPanel>
                            </Border>
                        </StackPanel>
                    </Grid>
                </Border>

                <!-- ПРАВАЯ ОСНОВНАЯ ОБЛАСТЬ -->
                <Grid Grid.Column="1">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="46"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="46"/>
                    </Grid.RowDefinitions>

                    <!-- ВЕРХНЯЯ ПАНЕЛЬ ЗАГОЛОВКА (ПЕРЕТАСКИВАЕМАЯ) -->
                    <Border x:Name="TitleBar" Grid.Row="0" Background="Transparent" BorderBrush="#1A2233" BorderThickness="0,0,0,1" Padding="20,0,12,0">
                        <DockPanel>
                            <TextBlock x:Name="TxtPageTitle" DockPanel.Dock="Left" Text="Главная — Быстрый старт в 1 клик"
                                       FontSize="14.5" FontWeight="Bold" Foreground="#E2E8F0" VerticalAlignment="Center"/>
                            <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
                                <Button x:Name="BtnMin" Style="{StaticResource WinCtrlBtn}" Content="&#xE921;" FontFamily="Segoe MDL2 Assets" FontSize="10" Margin="0,0,4,0"/>
                                <Button x:Name="BtnClose" Style="{StaticResource WinCtrlBtn}" Content="&#xE8BB;" FontFamily="Segoe MDL2 Assets" FontSize="10"/>
                            </StackPanel>
                        </DockPanel>
                    </Border>

                    <!-- КОНТЕЙНЕР СТРАНИЦ -->
                    <Grid Grid.Row="1">

                        <!-- ==================== СТРАНИЦА 1: ГЛАВНАЯ (1 КЛИК) ==================== -->
                        <ScrollViewer x:Name="PageHome" VerticalScrollBarVisibility="Auto" Padding="22,18,22,18" Visibility="Visible">
                            <StackPanel>
                                <!-- Живая строка HUD-метрик железа -->
                                <Grid Margin="0,0,0,16">
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="*"/>
                                        <ColumnDefinition Width="12"/>
                                        <ColumnDefinition Width="*"/>
                                        <ColumnDefinition Width="12"/>
                                        <ColumnDefinition Width="*"/>
                                    </Grid.ColumnDefinitions>

                                    <Border Grid.Column="0" Background="#131926" BorderBrush="#233046" BorderThickness="1" CornerRadius="12" Padding="14,11">
                                        <StackPanel>
                                            <TextBlock Text="ПРОЦЕССОР" FontSize="10" FontWeight="Bold" Foreground="#64748B"/>
                                            <TextBlock x:Name="HudCpuText" Text="Загрузка..." FontSize="12.5" FontWeight="SemiBold" Foreground="#F1F5F9" Margin="0,4,0,0" TextTrimming="CharacterEllipsis"/>
                                        </StackPanel>
                                    </Border>

                                    <Border Grid.Column="2" Background="#131926" BorderBrush="#233046" BorderThickness="1" CornerRadius="12" Padding="14,11">
                                        <StackPanel>
                                            <TextBlock Text="ВИДЕОКАРТА" FontSize="10" FontWeight="Bold" Foreground="#64748B"/>
                                            <TextBlock x:Name="HudGpuText" Text="Загрузка..." FontSize="12.5" FontWeight="SemiBold" Foreground="#F1F5F9" Margin="0,4,0,0" TextTrimming="CharacterEllipsis"/>
                                        </StackPanel>
                                    </Border>

                                    <Border Grid.Column="4" Background="#131926" BorderBrush="#233046" BorderThickness="1" CornerRadius="12" Padding="14,11">
                                        <StackPanel>
                                            <TextBlock Text="ПАМЯТЬ И ДИСК C:" FontSize="10" FontWeight="Bold" Foreground="#64748B"/>
                                            <TextBlock x:Name="HudRamDiskText" Text="Загрузка..." FontSize="12.5" FontWeight="SemiBold" Foreground="#10B981" Margin="0,4,0,0" TextTrimming="CharacterEllipsis"/>
                                        </StackPanel>
                                    </Border>
                                </Grid>

                                <!-- ГЛАВНАЯ КАРТОЧКА v6: АВТО-ИГРОВОЙ + ТИХИЙ РЕЖИМ (1 КЛИК И ЗАБЫТЬ) -->
                                <Border CornerRadius="14" BorderBrush="#1F4A3D" BorderThickness="1.5" Padding="22">
                                    <Border.Background>
                                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                            <GradientStop Color="#101D26" Offset="0"/>
                                            <GradientStop Color="#0F2623" Offset="1"/>
                                        </LinearGradientBrush>
                                    </Border.Background>
                                    <StackPanel>
                                        <DockPanel LastChildFill="True">
                                            <TextBlock x:Name="TxtAutoModeBadge" DockPanel.Dock="Right" Margin="12,0,0,0" Text="НЕ УСТАНОВЛЕН" FontWeight="Bold" FontSize="12" Foreground="#94A3B8" VerticalAlignment="Center"/>
                                            <TextBlock Text="Авто-игровой + Тихий режим v7.0 (1 клик и забыть)" FontSize="19.5" FontWeight="Bold" Foreground="#F8FAFC" TextWrapping="Wrap"/>
                                        </DockPanel>
                                        <TextBlock Margin="0,8,0,0" Foreground="#CBD5E1" TextWrapping="Wrap" LineHeight="20"
                                                   Text="Один раз нажми кнопку ниже — и больше ничего открывать не нужно! Программа установится в C:\PC-Helper, применит все постоянные ускорители (MPO-фикс AMD, MMCSS, ULPS, телеметрия, сеть, ускорение Discord, файл подкачки 16 ГБ, TdrDelay, Комфорт Windows v7 — settings.xml НЕ трогает!) и будет тихо сидеть иконкой возле часов: сама узнаёт любые игры, охраняет папку «Загрузки» от вирусов, держит режим «Кино / YouTube», таймер выключения и авто-щит безопасности раз в день."/>

                                        <CheckBox x:Name="ChkNightQuietDefault" IsChecked="False" Margin="0,12,0,0" Foreground="#A7F3D0"
                                                  Content="Включить «Ночной тихий» игровой профиль по умолчанию (тише кулер CPU; всегда можно переключить возле часов)"/>

                                        <Button x:Name="BtnInstallAutoMode" Style="{StaticResource HeroButton}" Margin="0,14,0,0" Height="54"
                                                Content="УСТАНОВИТЬ АВТО-ИГРОВОЙ РЕЖИМ v7.0 (1 КЛИК И ЗАБЫТЬ)"/>

                                        <WrapPanel Margin="0,10,0,0">
                                            <Button x:Name="BtnOneClick" Style="{StaticResource GhostButton}" Margin="0,0,10,6"
                                                    Content="Просто проверить ПК на вирусы и почистить мусор"/>
                                            <Button x:Name="BtnUninstallAutoMode" Style="{StaticResource GhostButton}" Foreground="#FCA5A5" Margin="0,0,0,6"
                                                    Content="Удалить авто-режим и вернуть стандарт Windows"/>
                                        </WrapPanel>

                                        <TextBox x:Name="TxtAutoModeLog" Visibility="Collapsed" Margin="0,10,0,0" Height="155" IsReadOnly="True"
                                                 TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" Background="#0C111B" Foreground="#E2E8F0"
                                                 BorderBrush="#1F4A3D" FontFamily="Consolas" FontSize="11.5" Padding="10"/>
                                    </StackPanel>
                                </Border>

                                <!-- Карточка v7.0: Комфорт и «резкий» Windows (100% обратимо) -->
                                <Border Margin="0,14,0,0" BorderBrush="#3B2F63" BorderThickness="1.5" CornerRadius="14" Padding="18">
                                    <Border.Background>
                                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                            <GradientStop Color="#16142A" Offset="0"/>
                                            <GradientStop Color="#111A2B" Offset="1"/>
                                        </LinearGradientBrush>
                                    </Border.Background>
                                    <StackPanel>
                                        <TextBlock Text="Комфорт и «резкий» Windows v7.0 (чтобы комп летал каждый день)" FontSize="15" FontWeight="Bold" Foreground="#C4B5FD"/>
                                        <TextBlock Margin="0,5,0,6" Foreground="#CBD5E1" TextWrapping="Wrap" LineHeight="19"
                                                   Text="Безопасные улучшения на каждый день (100% обратимы в 1 клик): убирает тормозной веб-поиск и рекламу, отключает писк «Залипания клавиш» в играх и не даёт Windows убавлять громкость игры при звонках в Discord."/>
                                        <CheckBox x:Name="ChkComfortNoAds" IsChecked="True" Content="Убрать веб-поиск Bing из «Пуска», рекламу, виджеты новостей и показать реальные расширения файлов (.exe)"/>
                                        <CheckBox x:Name="ChkComfortSnappy" IsChecked="True" Content="Ускорить отклик меню (50 мс) + отключить «Залипание клавиш» (5× Shift больше не свернёт игру!)"/>
                                        <CheckBox x:Name="ChkComfortAudio" IsChecked="True" Foreground="#A7F3D0" Content="Не приглушать звук игры/YouTube при звонках в Discord + убрать экраны «Завершите настройку»"/>
                                        <CheckBox x:Name="ChkComfortAnimations" IsChecked="True" Foreground="#93C5FD" Content="Вернуть/сохранить плавные анимации окон и прозрачность Windows (FPS в играх не режет!)"/>
                                        <WrapPanel Margin="0,8,0,0">
                                            <Button x:Name="BtnApplyComfort" Style="{StaticResource AccentButton}" Padding="16,9" FontSize="12.5" Margin="0,0,10,6"
                                                    Content="ПРИМЕНИТЬ КОМФОРТ И РЕЗКИЙ WINDOWS"/>
                                            <Button x:Name="BtnRevertComfort" Style="{StaticResource GhostButton}" Margin="0,0,0,6"
                                                    Content="Вернуть стандарт Windows"/>
                                        </WrapPanel>
                                        <TextBox x:Name="TxtComfortLog" Visibility="Collapsed" Margin="0,8,0,0" Height="95" IsReadOnly="True"
                                                 TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" Background="#0E131D" Foreground="#E2E8F0"
                                                 BorderBrush="#3B2F63" FontFamily="Consolas" FontSize="11.5" Padding="10"/>
                                    </StackPanel>
                                </Border>

                                <!-- Карточка закрепления идеального settings.xml GTA V намертво -->
                                <Border Margin="0,14,0,0" BorderBrush="#2A3E68" BorderThickness="1.5" CornerRadius="14" Padding="18">
                                    <Border.Background>
                                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                            <GradientStop Color="#121A2E" Offset="0"/>
                                            <GradientStop Color="#181730" Offset="1"/>
                                        </LinearGradientBrush>
                                    </Border.Background>
                                    <StackPanel>
                                        <TextBlock Text="Идеальный settings.xml для GTA V / Majestic RP (закрепить намертво)" FontSize="15" FontWeight="Bold" Foreground="#93C5FD"/>
                                        <TextBlock Margin="0,5,0,6" Foreground="#CBD5E1" TextWrapping="Wrap" LineHeight="19"
                                                   Text="Уберёт скрытые тормоза из чужих конфигов (SamplingMode=0 без 4K-скейлинга, Отражения=0, Тени=0, DirectX 11, VSync выкл), сам пропишет твою настоящую видеокарту и разрешение экрана и поставит галочку «Только чтение», чтобы игра не могла сбросить настройки!"/>
                                        <CheckBox x:Name="ChkGtaAntiCrash" IsChecked="True" Foreground="#34D399" Content="Убрать паузу при сворачивании (PauseOnFocusLoss = 0)"/>
                                        <CheckBox x:Name="ChkGtaBorderless" IsChecked="True" Content="Режим «Окно без рамки» (стабильнее держит Alt+Tab)"/>
                                        <WrapPanel Margin="0,8,0,0">
                                            <Button x:Name="BtnGtaUltraBoost" Style="{StaticResource AccentButton}" Padding="16,10" FontSize="13" Margin="0,0,10,6"
                                                    Content="ПРИМЕНИТЬ settings.xml И ЗАКРЕПИТЬ НАМЕРТВО (ТОЛЬКО ЧТЕНИЕ)"/>
                                            <Button x:Name="BtnGtaUltraRevert" Style="{StaticResource GhostButton}" Margin="0,0,0,6"
                                                    Content="Снять защиту и вернуть бэкап"/>
                                        </WrapPanel>
                                        <TextBox x:Name="TxtGtaLog" Visibility="Collapsed" Margin="0,8,0,0" Height="115" IsReadOnly="True"
                                                 TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" Background="#0E131D" Foreground="#E2E8F0"
                                                 BorderBrush="#2A3E68" FontFamily="Consolas" FontSize="11.5" Padding="10"/>
                                    </StackPanel>
                                </Border>

                                <!-- Карточка v7.3: Оптимизация Dying Light 2: Stay Human (Xeon + RX 570 8 ГБ) -->
                                <Border Margin="0,14,0,0" BorderBrush="#7C2D12" BorderThickness="1.5" CornerRadius="14" Padding="18">
                                    <Border.Background>
                                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                            <GradientStop Color="#221310" Offset="0"/>
                                            <GradientStop Color="#161422" Offset="1"/>
                                        </LinearGradientBrush>
                                    </Border.Background>
                                    <StackPanel>
                                        <TextBlock Text="Dying Light 2: Stay Human — Оптимизация под Xeon + RX 570 (8 ГБ)" FontSize="15" FontWeight="Bold" Foreground="#FDBA74"/>
                                        <TextBlock Margin="0,5,0,6" Foreground="#CBD5E1" TextWrapping="Wrap" LineHeight="19"
                                                   Text="Включит стабильный DirectX 11 без фризов на RX 570 (AsyncCompute=0), уберёт тяжёлый туман/отражения/контактные тени (+35% FPS), оставит чёткие Высокие текстуры под 8 ГБ видеопамяти, выдаст высокий приоритет GPU и очистит кэш шейдеров. После 1-го запуска игры нажми кнопку ниже, а внутри игры выбери AMD FSR 2.0 → Качество!"/>
                                        <WrapPanel Margin="0,6,0,0">
                                            <Button x:Name="BtnDl2Boost" Style="{StaticResource HeroButton}" Padding="16,9" FontSize="12.5" Margin="0,0,10,6"
                                                    Content="ОПТИМИЗИРОВАТЬ DYING LIGHT 2 (video.scr + GPU + ШЕЙДЕРЫ)"/>
                                            <Button x:Name="BtnDl2Revert" Style="{StaticResource GhostButton}" Margin="0,0,0,6"
                                                    Content="Вернуть бэкап video.scr"/>
                                        </WrapPanel>
                                        <TextBox x:Name="TxtDl2Log" Visibility="Collapsed" Margin="0,8,0,0" Height="130" IsReadOnly="True"
                                                 TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" Background="#0E131D" Foreground="#E2E8F0"
                                                 BorderBrush="#7C2D12" FontFamily="Consolas" FontSize="11.5" Padding="10"/>
                                    </StackPanel>
                                </Border>

                                <!-- Компактная карточка ручной очистки ОЗУ (для теста или без авто-режима) -->
                                <Border Margin="0,14,0,0" Background="#121A24" BorderBrush="#233046" BorderThickness="1" CornerRadius="14" Padding="16">
                                    <StackPanel>
                                        <DockPanel LastChildFill="True">
                                            <TextBlock x:Name="TxtAutoRamBadge" DockPanel.Dock="Right" Margin="12,0,0,0" Text="РУЧНОЙ" FontWeight="Bold" FontSize="11.5" Foreground="#64748B" VerticalAlignment="Center"/>
                                            <TextBlock Text="Быстрая очистка резервной памяти ОЗУ (как ISLC)" FontSize="14" FontWeight="Bold" Foreground="#6EE7B7" TextWrapping="Wrap"/>
                                        </DockPanel>
                                        <WrapPanel Margin="0,10,0,0">
                                            <Button x:Name="BtnPurgeRamNow" Style="{StaticResource GhostButton}" Margin="0,0,10,4"
                                                    Content="Очистить резервную память прямо сейчас"/>
                                            <Button x:Name="BtnToggleAutoRam" Style="{StaticResource GhostButton}" Margin="0,0,0,4"
                                                    Content="Включить временный авто-очиститель (пока открыто окно)"/>
                                        </WrapPanel>
                                        <TextBlock x:Name="TxtAutoRamStatus" Margin="0,6,0,0" FontSize="12" Foreground="#94A3B8"
                                                   Text="В режиме v6 авто-очистка ОЗУ работает сама возле часов, когда запущена игра."/>
                                    </StackPanel>
                                </Border>

                                <!-- Блок 3 понятных вердиктов после нажатия 1-клика -->
                                <Border x:Name="PanelQuickResult" Visibility="Collapsed" Margin="0,16,0,0" Background="#121824" BorderBrush="#26344B" BorderThickness="1" CornerRadius="14" Padding="20">
                                    <StackPanel>
                                        <TextBlock x:Name="TxtQuickVerdictTitle" Text="Готово!" FontSize="18" FontWeight="Bold" Foreground="#10B981" TextWrapping="Wrap"/>

                                        <Border x:Name="CardRat" Margin="0,14,0,0" Background="#161E2E" BorderBrush="#26344B" BorderThickness="1.5" CornerRadius="11" Padding="14">
                                            <StackPanel>
                                                <DockPanel LastChildFill="True">
                                                    <TextBlock x:Name="TxtRatBadge" DockPanel.Dock="Right" Margin="14,0,0,0" Text="ЧИСТО" FontWeight="Bold" FontSize="12.5" Foreground="#22C55E" VerticalAlignment="Center"/>
                                                    <TextBlock Text="1. РАТНИК (скрытая слежка и чужой доступ)" FontWeight="Bold" FontSize="13.5" Foreground="#F8FAFC" TextWrapping="Wrap"/>
                                                </DockPanel>
                                                <TextBlock x:Name="TxtRatDesc" Margin="0,6,0,0" Foreground="#CBD5E1" TextWrapping="Wrap" LineHeight="19"/>
                                            </StackPanel>
                                        </Border>

                                        <Border x:Name="CardMiner" Margin="0,10,0,0" Background="#161E2E" BorderBrush="#26344B" BorderThickness="1.5" CornerRadius="11" Padding="14">
                                            <StackPanel>
                                                <DockPanel LastChildFill="True">
                                                    <TextBlock x:Name="TxtMinerBadge" DockPanel.Dock="Right" Margin="14,0,0,0" Text="ЧИСТО" FontWeight="Bold" FontSize="12.5" Foreground="#22C55E" VerticalAlignment="Center"/>
                                                    <TextBlock Text="2. МАЙНЕР (скрытая добыча крипты, режущая FPS)" FontWeight="Bold" FontSize="13.5" Foreground="#F8FAFC" TextWrapping="Wrap"/>
                                                </DockPanel>
                                                <TextBlock x:Name="TxtMinerDesc" Margin="0,6,0,0" Foreground="#CBD5E1" TextWrapping="Wrap" LineHeight="19"/>
                                            </StackPanel>
                                        </Border>

                                        <Border x:Name="CardFps" Margin="0,10,0,0" Background="#161E2E" BorderBrush="#26344B" BorderThickness="1.5" CornerRadius="11" Padding="14">
                                            <StackPanel>
                                                <DockPanel LastChildFill="True">
                                                    <TextBlock x:Name="TxtFpsBadge" DockPanel.Dock="Right" Margin="14,0,0,0" Text="ГОТОВО" FontWeight="Bold" FontSize="12.5" Foreground="#3B82F6" VerticalAlignment="Center"/>
                                                    <TextBlock Text="3. ПРОКАЧКА FPS, ОЧИСТКА И ЖЕЛЕЗО" FontWeight="Bold" FontSize="13.5" Foreground="#F8FAFC" TextWrapping="Wrap"/>
                                                </DockPanel>
                                                <TextBlock x:Name="TxtFpsDesc" Margin="0,6,0,0" Foreground="#CBD5E1" TextWrapping="Wrap" LineHeight="19"/>
                                            </StackPanel>
                                        </Border>

                                        <Border Margin="0,12,0,0" Background="#0D121C" BorderBrush="#2D3B52" BorderThickness="1" CornerRadius="10" Padding="13">
                                            <StackPanel>
                                                <TextBlock Text="Что делать прямо сейчас:" FontWeight="Bold" Foreground="#F8FAFC"/>
                                                <TextBlock x:Name="TxtQuickActionAdvice" Margin="0,4,0,0" Foreground="#E2E8F0" TextWrapping="Wrap" LineHeight="20"/>
                                            </StackPanel>
                                        </Border>

                                        <WrapPanel Margin="0,14,0,0">
                                            <Button x:Name="BtnQuickOpenReport" Style="{StaticResource AccentButton}" Margin="0,0,10,6" Content="Открыть отчёт (скинуть другу)"/>
                                            <Button x:Name="BtnQuickDrWeb" Style="{StaticResource GhostButton}" Margin="0,0,10,6" Content="Скачать Dr.Web CureIt!"/>
                                            <Button x:Name="BtnQuickShowDetails" Style="{StaticResource GhostButton}" Margin="0,0,0,6" Content="Все 17 проверок подробно"/>
                                        </WrapPanel>
                                    </StackPanel>
                                </Border>

                                <!-- Памятка для RX 570 и Discord -->
                                <Border Margin="0,16,0,0" Background="#131926" BorderBrush="#233046" BorderThickness="1" CornerRadius="12" Padding="16">
                                    <StackPanel>
                                        <TextBlock Text="Бонус +плавность в Majestic RP (настроить руками за 1 минуту):" FontWeight="Bold" Foreground="#F8FAFC" Margin="0,0,0,6"/>
                                        <TextBlock Foreground="#94A3B8" TextWrapping="Wrap" LineHeight="20"
                                                   Text="• В Discord: Настройки -> Расширенные -> выключи «Аппаратное ускорение», и выключи «Игровой оверлей».&#x0a;• В AMD Software (для RX 570): Игры -> Глобальная графика -> включи «Radeon Anti-Lag», выключи «Radeon Chill», «Улучшенную синхронизацию» и запись повторов.&#x0a;• Перед входом на сервер загляни в «Автозагрузка и ОЗУ» и закрой браузер (он ест 2–4 ГБ оперативки из 16)."/>
                                    </StackPanel>
                                </Border>
                            </StackPanel>
                        </ScrollViewer>

                        <!-- ==================== СТРАНИЦА 1Б: ИГРЫ И ПРОФИЛИ ==================== -->
                        <Grid x:Name="PageGames" Margin="22,18,22,14" Visibility="Collapsed">
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>

                            <Border Grid.Row="0" Background="#131926" BorderBrush="#233046" BorderThickness="1" CornerRadius="12" Padding="14" Margin="0,0,0,12">
                                <StackPanel>
                                    <TextBlock Text="Индивидуальная настройка мощности под каждую игру" FontSize="15" FontWeight="Bold" Foreground="#F8FAFC"/>
                                    <TextBlock Margin="0,5,0,0" FontSize="12" Foreground="#94A3B8" TextWrapping="Wrap" LineHeight="18"
                                               Text="• Максимум (зелёная молния) — 100% мощь Xeon, 0% парковки, таймер 1 мс, пауза обновлений, анти-сон, очистка ОЗУ (для Majestic RP).&#x0a;• Средний / Тихий игровой (бирюзовая) — 99% CPU без воя кулера, 0% парковки, таймер 1 мс, пауза обновлений, анти-сон, очистка ОЗУ (для Dead by Daylight).&#x0a;• Лёгкий игровой (синяя) — тихий, но бодрый CPU (35–99%, 0% парковки), таймер 1 мс, пауза обновлений, анти-сон и очистка ОЗУ (для Roblox)."/>
                                </StackPanel>
                            </Border>

                            <ListView x:Name="ListGameProfiles" Grid.Row="1" Background="#0E131D" BorderBrush="#233046" Foreground="#E2E8F0" SelectionMode="Single">
                                <ListView.View>
                                    <GridView>
                                        <GridViewColumn Header="Игра" Width="200" DisplayMemberBinding="{Binding Name}"/>
                                        <GridViewColumn Header="Профиль мощности" Width="195" DisplayMemberBinding="{Binding ProfileText}"/>
                                        <GridViewColumn Header="Процессы (.exe)" Width="355" DisplayMemberBinding="{Binding ProcText}"/>
                                    </GridView>
                                </ListView.View>
                            </ListView>

                            <WrapPanel Grid.Row="2" Margin="0,10,0,0">
                                <Button x:Name="BtnProfMax" Style="{StaticResource HeroButton}" Padding="12,7" FontSize="12" Margin="0,0,8,6" Content="Максимум (100%)"/>
                                <Button x:Name="BtnProfQuiet" Style="{StaticResource AccentButton}" Padding="12,7" FontSize="12" Margin="0,0,8,6" Content="Средний (Тихий)"/>
                                <Button x:Name="BtnProfLight" Style="{StaticResource GhostButton}" Foreground="#60A5FA" Padding="12,7" FontSize="12" Margin="0,0,8,6" Content="Лёгкий (Бесшумный)"/>
                                <Button x:Name="BtnProfOff" Style="{StaticResource GhostButton}" Padding="12,7" FontSize="12" Margin="0,0,8,6" Content="Выкл"/>
                                <Button x:Name="BtnProfDelete" Style="{StaticResource GhostButton}" Foreground="#FCA5A5" Padding="12,7" FontSize="12" Margin="0,0,0,6" Content="Удалить игру"/>
                            </WrapPanel>

                            <Border Grid.Row="3" Margin="0,8,0,0" Background="#131926" BorderBrush="#233046" BorderThickness="1" CornerRadius="10" Padding="12">
                                <StackPanel>
                                    <DockPanel Margin="0,0,0,8">
                                        <Button x:Name="BtnPickGameFile" DockPanel.Dock="Left" Style="{StaticResource HeroButton}" Padding="16,8" FontSize="12.5"
                                                Content="Выбрать игру (ярлык с Рабочего стола или .exe) — мощность подберётся САМА!"/>
                                    </DockPanel>
                                    <DockPanel>
                                        <Button x:Name="BtnAddCustomGame" DockPanel.Dock="Right" Style="{StaticResource GhostButton}" Padding="12,5" FontSize="11.5" Content="Добавить вручную (авто-профиль)"/>
                                        <StackPanel Orientation="Horizontal">
                                            <TextBlock Text="Или вручную — Название:" VerticalAlignment="Center" Foreground="#64748B" Margin="0,0,6,0" FontSize="11.5"/>
                                            <TextBox x:Name="TxtNewGameName" Width="135" Background="#0E131D" Foreground="#F1F5F9" BorderBrush="#2D3A50" Padding="5,3" Margin="0,0,10,0" Text="CS2"/>
                                            <TextBlock Text="Процесс:" VerticalAlignment="Center" Foreground="#64748B" Margin="0,0,6,0" FontSize="11.5"/>
                                            <TextBox x:Name="TxtNewGameProc" Width="135" Background="#0E131D" Foreground="#F1F5F9" BorderBrush="#2D3A50" Padding="5,3" Text="cs2"/>
                                        </StackPanel>
                                    </DockPanel>
                                    <TextBlock x:Name="TxtGameProfStatus" Margin="0,6,0,0" FontSize="11.5" Foreground="#10B981" TextWrapping="Wrap"
                                               Text="Изменения подхватываются треем автоматически за 4 секунды."/>
                                </StackPanel>
                            </Border>
                        </Grid>

                        <!-- ==================== СТРАНИЦА 2: ПРОКАЧКА FPS (МАКСИМУМ) ==================== -->
                        <ScrollViewer x:Name="PageFps" VerticalScrollBarVisibility="Auto" Padding="22,18,22,18" Visibility="Collapsed">
                            <StackPanel>
                                <Border Background="#131926" BorderBrush="#233046" BorderThickness="1" CornerRadius="14" Padding="18">
                                    <StackPanel>
                                        <TextBlock Text="Максимальная безопасная прокачка под Xeon + RX 570 + Majestic RP" FontSize="16" FontWeight="Bold" Foreground="#F8FAFC"/>
                                        <TextBlock Text="Каждый пункт протестирован, не ломает античит и полностью возвращается кнопкой «Откатить»." FontSize="12" Foreground="#94A3B8" Margin="0,4,0,12"/>

                                        <CheckBox x:Name="ChkRestorePoint" IsChecked="True" Foreground="#10B981" Content="Создать точку восстановления Windows перед изменениями (страховка)"/>
                                        <CheckBox x:Name="ChkCpuPower" IsChecked="True" Content="Процессор Xeon: «Максимальная производительность» + отключение парковки ядер (0% сна) и PCIe"/>
                                        <CheckBox x:Name="ChkMmcss" IsChecked="True" Content="Приоритет игр MMCSS: высший приоритет видеокарты, процессора и чтения текстур с диска"/>
                                        <CheckBox x:Name="ChkGpuAmd" IsChecked="True" Content="Видеокарта AMD RX 570: отключить режим сна ULPS (убирает фризы) + приоритет GPU для GTA V / Majestic"/>
                                        <CheckBox x:Name="ChkGameDvr" IsChecked="True" Content="Включить Игровой режим, полностью выключить запись Xbox GameDVR и фоновые приложения Store"/>
                                        <CheckBox x:Name="ChkSsdMem" IsChecked="True" Content="Оптимизация под SSD и 16 ГБ ОЗУ: отключить лишний SysMain + проверить файл подкачки (от вылетов GTA V)"/>
                                        <CheckBox x:Name="ChkVisuals" IsChecked="False" Content="Опционально: отключить прозрачность и анимации окон Windows (на RX 570 почти не влияет на FPS)"/>
                                        <CheckBox x:Name="ChkNetGame" IsChecked="True" Content="Сеть для онлайн-RP: включить TCPNoDelay (меньше микрозадержек пакетов) + очистить DNS"/>
                                        <CheckBox x:Name="ChkRawMouse" IsChecked="False" Foreground="#F59E0B" Content="Опционально: отключить ускорение мыши (ровный прицел 1:1 — может быть непривычно на рабочем столе)"/>

                                        <WrapPanel Margin="0,14,0,0">
                                            <Button x:Name="BtnApplyFps" Style="{StaticResource HeroButton}" Padding="20,10" FontSize="13.5" Content="Применить выбранную прокачку FPS" Margin="0,0,10,6"/>
                                            <Button x:Name="BtnRevertFps" Style="{StaticResource GhostButton}" Content="Откатить всё к стандарту Windows" Margin="0,0,0,6"/>
                                        </WrapPanel>
                                    </StackPanel>
                                </Border>

                                <TextBlock Text="Журнал применения твиков:" FontWeight="SemiBold" Foreground="#94A3B8" Margin="2,14,0,6"/>
                                <TextBox x:Name="TxtFpsLog" Height="165" IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto"
                                         Background="#0E131D" Foreground="#CBD5E1" BorderBrush="#233046" FontFamily="Consolas" FontSize="12" Padding="12"/>
                            </StackPanel>
                        </ScrollViewer>

                        <!-- ==================== СТРАНИЦА 3: ДИАГНОСТИКА УГРОЗ ==================== -->
                        <Grid x:Name="PageDiag" Margin="22,18,22,14" Visibility="Collapsed">
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                            </Grid.RowDefinitions>

                            <DockPanel Grid.Row="0" Margin="0,0,0,12">
                                <StackPanel DockPanel.Dock="Left" Orientation="Horizontal">
                                    <Button x:Name="BtnRunDiag" Style="{StaticResource AccentButton}" Content="Запустить 17 глубоких проверок" Margin="0,0,10,0"/>
                                    <Button x:Name="BtnSaveReport" Style="{StaticResource GhostButton}" Content="Сохранить отчёт" IsEnabled="False"/>
                                </StackPanel>
                                <TextBlock x:Name="TxtDiagSummary" DockPanel.Dock="Right" VerticalAlignment="Center" Foreground="#94A3B8" FontWeight="SemiBold"
                                           Text="Только чтение — ничего не удаляет"/>
                            </DockPanel>

                            <ListView x:Name="ListDiag" Grid.Row="1" Background="#0E131D" BorderBrush="#233046" Foreground="#F1F5F9"
                                      ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                                <ListView.ItemContainerStyle>
                                    <Style TargetType="ListViewItem">
                                        <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
                                        <Setter Property="Padding" Value="3"/>
                                        <Setter Property="Background" Value="Transparent"/>
                                        <Setter Property="BorderThickness" Value="0"/>
                                    </Style>
                                </ListView.ItemContainerStyle>
                                <ListView.ItemTemplate>
                                    <DataTemplate>
                                        <Border Background="#151C2B" BorderBrush="#233046" BorderThickness="1" CornerRadius="10" Padding="12" Margin="2,3">
                                            <Grid>
                                                <Grid.ColumnDefinitions>
                                                    <ColumnDefinition Width="92"/>
                                                    <ColumnDefinition Width="*"/>
                                                </Grid.ColumnDefinitions>
                                                <Border Grid.Column="0" Background="{Binding BadgeBg}" CornerRadius="6" Padding="7,4" VerticalAlignment="Top" HorizontalAlignment="Left">
                                                    <TextBlock Text="{Binding BadgeText}" Foreground="{Binding BadgeFg}" FontWeight="Bold" FontSize="11"/>
                                                </Border>
                                                <StackPanel Grid.Column="1" Margin="8,0,0,0">
                                                    <TextBlock Text="{Binding Header}" FontWeight="Bold" Foreground="#F8FAFC" TextWrapping="Wrap"/>
                                                    <TextBlock Text="{Binding Summary}" Foreground="#CBD5E1" TextWrapping="Wrap" Margin="0,3,0,0"/>
                                                    <TextBlock Text="{Binding Details}" Foreground="#94A3B8" FontSize="11.5" TextWrapping="Wrap" Margin="0,6,0,0" FontFamily="Consolas"/>
                                                </StackPanel>
                                            </Grid>
                                        </Border>
                                    </DataTemplate>
                                </ListView.ItemTemplate>
                            </ListView>
                        </Grid>

                        <!-- ==================== СТРАНИЦА 4: ОЧИСТКА МУСОРА ==================== -->
                        <Grid x:Name="PageClean" Margin="22,18,22,14" Visibility="Collapsed">
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                            </Grid.RowDefinitions>

                            <Border Grid.Row="0" Background="#131926" BorderBrush="#233046" BorderThickness="1" CornerRadius="14" Padding="18">
                                <StackPanel>
                                    <TextBlock Text="Безопасная очистка системного и игрового мусора" FontSize="16" FontWeight="Bold" Foreground="#F8FAFC" Margin="0,0,0,10"/>
                                    <CheckBox x:Name="ChkUserTemp" IsChecked="True" Content="Временные файлы пользователя (%TEMP%)"/>
                                    <CheckBox x:Name="ChkWinTemp" IsChecked="True" Content="Временные файлы Windows (C:\Windows\Temp)"/>
                                    <CheckBox x:Name="ChkShaders" IsChecked="True" Content="Кэш шейдеров DirectX / AMD / NVIDIA (убирает микрофризы после редукса)"/>
                                    <CheckBox x:Name="ChkDiscord" IsChecked="True" Content="Кэш Discord (вход в аккаунт не слетает)"/>
                                    <CheckBox x:Name="ChkWer" IsChecked="True" Content="Старые отчёты о сбоях и дампы ошибок Windows"/>
                                    <CheckBox x:Name="ChkWinUpdate" IsChecked="False" Content="Кэш загруженных обновлений Windows (SoftwareDistribution)"/>
                                    <CheckBox x:Name="ChkRecycle" IsChecked="False" Foreground="#F59E0B" Content="Очистить Корзину Windows (удалит файлы из Корзины навсегда!)"/>

                                    <StackPanel Orientation="Horizontal" Margin="0,12,0,0">
                                        <Button x:Name="BtnMeasureClean" Style="{StaticResource GhostButton}" Content="Посчитать объём мусора" Margin="0,0,10,0"/>
                                        <Button x:Name="BtnRunClean" Style="{StaticResource HeroButton}" Padding="20,9" FontSize="13.5" Content="Очистить выбранное"/>
                                    </StackPanel>
                                </StackPanel>
                            </Border>

                            <TextBlock Grid.Row="1" Text="Журнал очистки:" FontWeight="SemiBold" Foreground="#94A3B8" Margin="2,12,0,6"/>
                            <TextBox x:Name="TxtCleanLog" Grid.Row="2" IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto"
                                     Background="#0E131D" Foreground="#CBD5E1" BorderBrush="#233046" FontFamily="Consolas" FontSize="12" Padding="12"/>
                        </Grid>

                        <!-- ==================== СТРАНИЦА 5: АВТОЗАГРУЗКА И ОЗУ ==================== -->
                        <Grid x:Name="PageStartup" Margin="22,16,22,14" Visibility="Collapsed">
                            <Grid.RowDefinitions>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="12"/>
                                <RowDefinition Height="*"/>
                            </Grid.RowDefinitions>

                            <!-- Верхняя половина: Автозагрузка -->
                            <Border Grid.Row="0" Background="#131926" BorderBrush="#233046" BorderThickness="1" CornerRadius="12" Padding="14">
                                <Grid>
                                    <Grid.RowDefinitions>
                                        <RowDefinition Height="Auto"/>
                                        <RowDefinition Height="*"/>
                                        <RowDefinition Height="Auto"/>
                                    </Grid.RowDefinitions>
                                    <DockPanel Grid.Row="0" Margin="0,0,0,8">
                                        <TextBlock Text="Автозагрузка с Windows (отключённые сохраняются в резерве)" FontWeight="Bold" Foreground="#F8FAFC" VerticalAlignment="Center"/>
                                        <Button x:Name="BtnRefreshStartup" DockPanel.Dock="Right" Style="{StaticResource GhostButton}" Padding="10,5" Content="Обновить"/>
                                    </DockPanel>
                                    <ListView x:Name="ListStartup" Grid.Row="1" Background="#0E131D" BorderBrush="#233046" Foreground="#E2E8F0" SelectionMode="Single">
                                        <ListView.View>
                                            <GridView>
                                                <GridViewColumn Header="Статус" Width="95" DisplayMemberBinding="{Binding Status}"/>
                                                <GridViewColumn Header="Программа" Width="170" DisplayMemberBinding="{Binding Name}"/>
                                                <GridViewColumn Header="Подсказка" Width="210" DisplayMemberBinding="{Binding Note}"/>
                                                <GridViewColumn Header="Путь" Width="260" DisplayMemberBinding="{Binding Command}"/>
                                            </GridView>
                                        </ListView.View>
                                    </ListView>
                                    <StackPanel Grid.Row="2" Orientation="Horizontal" Margin="0,8,0,0">
                                        <Button x:Name="BtnDisableStartup" Style="{StaticResource AccentButton}" Padding="12,6" FontSize="12" Content="Отключить выбранную" Margin="0,0,8,0"/>
                                        <Button x:Name="BtnEnableStartup" Style="{StaticResource GhostButton}" Padding="12,6" FontSize="12" Content="Вернуть обратно"/>
                                        <TextBlock x:Name="TxtStartupStatus" Margin="12,0,0,0" VerticalAlignment="Center" Foreground="#94A3B8" FontSize="12"/>
                                    </StackPanel>
                                </Grid>
                            </Border>

                            <!-- Нижняя половина: Пожиратели ОЗУ прямо сейчас -->
                            <Border Grid.Row="2" Background="#131926" BorderBrush="#233046" BorderThickness="1" CornerRadius="12" Padding="14">
                                <Grid>
                                    <Grid.RowDefinitions>
                                        <RowDefinition Height="Auto"/>
                                        <RowDefinition Height="*"/>
                                        <RowDefinition Height="Auto"/>
                                    </Grid.RowDefinitions>
                                    <DockPanel Grid.Row="0" Margin="0,0,0,8">
                                        <TextBlock Text="Освободить ОЗУ перед игрой (что сейчас ест память больше всего)" FontWeight="Bold" Foreground="#F8FAFC" VerticalAlignment="Center"/>
                                        <Button x:Name="BtnRefreshRam" DockPanel.Dock="Right" Style="{StaticResource GhostButton}" Padding="10,5" Content="Обновить"/>
                                    </DockPanel>
                                    <ListView x:Name="ListHeavyRam" Grid.Row="1" Background="#0E131D" BorderBrush="#233046" Foreground="#E2E8F0" SelectionMode="Single">
                                        <ListView.View>
                                            <GridView>
                                                <GridViewColumn Header="Память" Width="95" DisplayMemberBinding="{Binding MemoryText}"/>
                                                <GridViewColumn Header="Программа" Width="185" DisplayMemberBinding="{Binding ProcessName}"/>
                                                <GridViewColumn Header="Окон/процессов" Width="115" DisplayMemberBinding="{Binding Instances}"/>
                                                <GridViewColumn Header="Что это" Width="320" DisplayMemberBinding="{Binding Hint}"/>
                                            </GridView>
                                        </ListView.View>
                                    </ListView>
                                    <StackPanel Grid.Row="2" Orientation="Horizontal" Margin="0,8,0,0">
                                        <Button x:Name="BtnKillHeavyApp" Style="{StaticResource GhostButton}" Foreground="#F59E0B" Padding="12,6" FontSize="12" Content="Закрыть выбранную программу (освободить ОЗУ)"/>
                                        <TextBlock x:Name="TxtRamStatus" Margin="12,0,0,0" VerticalAlignment="Center" Foreground="#94A3B8" FontSize="12"/>
                                    </StackPanel>
                                </Grid>
                            </Border>
                        </Grid>

                        <!-- ==================== СТРАНИЦА 6: АНТИВИРУСЫ (ПРОФИ) ==================== -->
                        <ScrollViewer x:Name="PageAv" VerticalScrollBarVisibility="Auto" Padding="22,18,22,18" Visibility="Collapsed">
                            <StackPanel>
                                <!-- Карточка v7.0: Сторож папки «Загрузки», VirusTotal и Авто-щит -->
                                <Border Background="#111C26" BorderBrush="#1F4A3D" BorderThickness="1.5" CornerRadius="14" Padding="18" Margin="0,0,0,14">
                                    <StackPanel>
                                        <DockPanel LastChildFill="True">
                                            <TextBlock x:Name="TxtDlGuardBadge" DockPanel.Dock="Right" Margin="12,0,0,0" Text="ВКЛЮЧЁН" FontWeight="Bold" FontSize="12" Foreground="#10B981" VerticalAlignment="Center"/>
                                            <TextBlock Text="Сторож папки «Загрузки» (v7.0) + VirusTotal + Авто-щит" FontSize="15.5" FontWeight="Bold" Foreground="#6EE7B7"/>
                                        </DockPanel>
                                        <TextBlock Margin="0,6,0,8" Foreground="#CBD5E1" TextWrapping="Wrap" LineHeight="19"
                                                   Text="Следит ТОЛЬКО за папкой «Загрузки» (Steam и Epic не трогает!). Каждый новый .exe/.msi/.scr/.bat/.ps1/.zip прогоняется через Windows Defender, проверку опасных скриптов и подписи. Если файл без подписи или опасен — выскочит предупреждение возле часов с 1-клик проверкой в VirusTotal (70 антивирусов)."/>
                                        <CheckBox x:Name="ChkDownloadGuardOn" IsChecked="True" Foreground="#A7F3D0"
                                                  Content="Включить автоматическую защиту папки «Загрузки» возле часов"/>

                                        <Grid Margin="0,8,0,0">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="Auto"/>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="Auto"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" Text="API-ключ VirusTotal (необязательно):" VerticalAlignment="Center" Foreground="#94A3B8" Margin="0,0,10,0" FontSize="12"/>
                                            <TextBox x:Name="TxtVtApiKey" Grid.Column="1" Background="#0C111B" Foreground="#F1F5F9" BorderBrush="#2D3A50" Padding="8,6" FontSize="12"
                                                     ToolTip="Оставь пустым — проверка откроется в браузере в 1 клик. С бесплатным ключом сразу напишет X/70 антивирусов прямо в уведомлении!"/>
                                            <Button x:Name="BtnSaveGuardSettings" Grid.Column="2" Style="{StaticResource AccentButton}" Margin="8,0,0,0" Padding="14,7" FontSize="12" Content="Сохранить"/>
                                        </Grid>

                                        <WrapPanel Margin="0,10,0,0">
                                            <Button x:Name="BtnRunShieldNow" Style="{StaticResource GhostButton}" Margin="0,0,8,6" Content="Проверить авто-щит (4 флага) сейчас"/>
                                            <Button x:Name="BtnOpenVtSite" Style="{StaticResource GhostButton}" Margin="0,0,8,6" Content="Открыть VirusTotal.com"/>
                                            <Button x:Name="BtnRefreshDlLog" Style="{StaticResource GhostButton}" Margin="0,0,0,6" Content="Обновить журнал"/>
                                        </WrapPanel>

                                        <TextBlock x:Name="TxtDownloadGuardStatus" Margin="0,6,0,6" Foreground="#94A3B8" FontSize="12" TextWrapping="Wrap"/>

                                        <ListView x:Name="ListDownloadLog" Height="115" Background="#0C111B" BorderBrush="#233046" Foreground="#E2E8F0" SelectionMode="Single">
                                            <ListView.View>
                                                <GridView>
                                                    <GridViewColumn Header="Время" Width="85" DisplayMemberBinding="{Binding Timestamp}"/>
                                                    <GridViewColumn Header="Статус" Width="80" DisplayMemberBinding="{Binding Severity}"/>
                                                    <GridViewColumn Header="Файл" Width="180" DisplayMemberBinding="{Binding FileName}"/>
                                                    <GridViewColumn Header="Итог (2× клик = VirusTotal)" Width="360" DisplayMemberBinding="{Binding Reasons}"/>
                                                </GridView>
                                            </ListView.View>
                                        </ListView>
                                    </StackPanel>
                                </Border>

                                <Border Background="#131926" BorderBrush="#233046" BorderThickness="1" CornerRadius="14" Padding="20">
                                    <StackPanel>
                                        <TextBlock Text="Профессиональные официальные сканеры (бесплатно, без установки)" FontSize="16" FontWeight="Bold" Foreground="#F8FAFC"/>
                                        <TextBlock Margin="0,8,0,0" Foreground="#CBD5E1" TextWrapping="Wrap" LineHeight="20"
                                                   Text="Наш диагност отлично ловит поведение и укрытия ратников/майнеров, но для 100% лечения по антивирусным базам используй одну из этих двух официальных утилит (скачал, прогнал, удалил):"/>
                                        <WrapPanel Margin="0,14,0,0">
                                            <Button x:Name="BtnOpenDrWeb" Style="{StaticResource HeroButton}" Padding="16,10" FontSize="13" Margin="0,0,10,8" Content="1. Скачать Dr.Web CureIt!"/>
                                            <Button x:Name="BtnOpenKvrt" Style="{StaticResource AccentButton}" Margin="0,0,10,8" Content="2. Скачать Kaspersky Virus Removal Tool"/>
                                            <Button x:Name="BtnOpenAutoruns" Style="{StaticResource GhostButton}" Margin="0,0,0,8" Content="3. Microsoft Autoruns"/>
                                        </WrapPanel>
                                    </StackPanel>
                                </Border>

                                <Border Margin="0,14,0,0" Background="#131926" BorderBrush="#233046" BorderThickness="1" CornerRadius="14" Padding="20">
                                    <StackPanel>
                                        <TextBlock Text="Встроенная проверка Windows Defender" FontSize="15" FontWeight="Bold" Foreground="#F8FAFC"/>
                                        <TextBlock Margin="0,6,0,12" Foreground="#CBD5E1" TextWrapping="Wrap"
                                                   Text="Глубокая автономная проверка (Offline Scan) перезагрузит компьютер и проверит его ДО загрузки Windows — отлично против хитрых майнеров и руткитов."/>
                                        <WrapPanel>
                                            <Button x:Name="BtnDefenderQuick" Style="{StaticResource AccentButton}" Content="Быстрая проверка Windows Defender" Margin="0,0,10,8"/>
                                            <Button x:Name="BtnDefenderOffline" Style="{StaticResource GhostButton}" Foreground="#F59E0B" Content="Глубокая проверка до запуска Windows (перезагрузка!)" Margin="0,0,0,8"/>
                                        </WrapPanel>
                                        <TextBlock x:Name="TxtAvStatus" Margin="0,8,0,0" Foreground="#94A3B8" TextWrapping="Wrap"/>
                                    </StackPanel>
                                </Border>

                                <Border Margin="0,14,0,0" Background="#1D1216" BorderBrush="#7F1D1D" BorderThickness="1" CornerRadius="14" Padding="18">
                                    <StackPanel>
                                        <TextBlock Text="Точечное удаление майнера XMRig (winwm.scr / MicrosoftDrive)" FontWeight="Bold" Foreground="#FCA5A5"/>
                                        <TextBlock Margin="0,5,0,10" Foreground="#FECACA" TextWrapping="Wrap" LineHeight="19"
                                                   Text="Если диагностика снова обнаружит C:\ProgramData\MicrosoftDrive\winwm.scr — эта кнопка остановит процесс, удалит сторожа из Планировщика и снимет опасные исключения Defender."/>
                                        <Button x:Name="BtnRemoveMiner" Style="{StaticResource DangerButton}" HorizontalAlignment="Left" Padding="16,9" FontSize="12.5"
                                                Content="Удалить майнер winwm.scr и почистить хвосты"/>
                                        <TextBox x:Name="TxtCureLog" Visibility="Collapsed" Margin="0,10,0,0" Height="130" IsReadOnly="True"
                                                 TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" Background="#0E131D" Foreground="#E2E8F0"
                                                 BorderBrush="#7F1D1D" FontFamily="Consolas" FontSize="11.5" Padding="10"/>
                                    </StackPanel>
                                </Border>

                                <Border Margin="0,14,0,0" Background="#211317" BorderBrush="#7F1D1D" BorderThickness="1" CornerRadius="14" Padding="18">
                                    <StackPanel>
                                        <TextBlock Text="Если реально подтвердился ратник (RAT):" FontWeight="Bold" Foreground="#FCA5A5"/>
                                        <TextBlock Margin="0,6,0,0" Foreground="#FECACA" TextWrapping="Wrap" LineHeight="20"
                                                   Text="Самый надёжный на 100% способ избавиться от ратника навсегда (и заодно получить самый большой прирост FPS) — чистая переустановка Windows с флешки и смена паролей (Steam, почта, Discord, банки) с телефона."/>
                                    </StackPanel>
                                </Border>
                            </StackPanel>
                        </ScrollViewer>
                    </Grid>

                    <!-- НИЖНЯЯ СТРОКА СОСТОЯНИЯ HUD -->
                    <Border Grid.Row="2" Background="#101520" BorderBrush="#1A2233" BorderThickness="0,1,0,0" CornerRadius="0,0,16,0" Padding="20,0">
                        <DockPanel>
                            <ProgressBar x:Name="MainProgress" DockPanel.Dock="Right" Width="190" Height="8" VerticalAlignment="Center"
                                         IsIndeterminate="False" Visibility="Collapsed" Background="#1E293B" Foreground="#10B981" BorderThickness="0"/>
                            <TextBlock x:Name="TxtStatusBar" Text="Готов к работе. Нажми зелёную кнопку на главном экране." Foreground="#94A3B8" FontSize="12" VerticalAlignment="Center"/>
                        </DockPanel>
                    </Border>
                </Grid>
            </Grid>
        </Border>
    </Grid>
</Window>
'@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$window = [Windows.Markup.XamlReader]::Load($reader)

$ui = @{}
$xaml.SelectNodes('//*[@*[contains(translate(name(.),"n","N"),"Name")]]') | ForEach-Object {
    $name = $_.Attributes['x:Name']
    if ($name) { $ui[$name.Value] = $window.FindName($name.Value) }
}

# Перетаскивание безрамочного окна и кнопки управления
$ui['TitleBar'].Add_MouseLeftButtonDown({
    if ($_.ChangedButton -eq 'Left') { try { $window.DragMove() } catch {} }
})
$ui['BtnMin'].Add_Click({ $window.WindowState = 'Minimized' })
$ui['BtnClose'].Add_Click({ $window.Close() })

# Проверка прав администратора
$bc = [System.Windows.Media.BrushConverter]::new()
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if ($isAdmin) {
    $ui['TxtAdminBadge'].Text = 'Права администратора: ОК'
    $ui['TxtAdminBadge'].Foreground = $bc.ConvertFromString('#10B981')
} else {
    $ui['TxtAdminBadge'].Text = 'Обычный режим (часть твиков скрыта)'
    $ui['TxtAdminBadge'].Foreground = $bc.ConvertFromString('#F59E0B')
}

# --- Навигация бокового меню ---
$script:NavMap = @(
    @{ Btn = 'NavHome';    Page = 'PageHome';    Title = 'Главная — Проверка и максимум FPS в 1 клик' },
    @{ Btn = 'NavGames';   Page = 'PageGames';   Title = 'Игры и профили — Настройка мощности под каждую игру' },
    @{ Btn = 'NavFps';     Page = 'PageFps';     Title = 'Прокачка FPS — Максимальные безопасные настройки' },
    @{ Btn = 'NavDiag';    Page = 'PageDiag';    Title = 'Диагностика угроз — 17 глубоких проверок' },
    @{ Btn = 'NavClean';   Page = 'PageClean';   Title = 'Очистка мусора — Шейдеры, Temp и Discord' },
    @{ Btn = 'NavStartup'; Page = 'PageStartup'; Title = 'Автозагрузка и освобождение ОЗУ перед игрой' },
    @{ Btn = 'NavAv';      Page = 'PageAv';      Title = 'Антивирусы — Официальные сканеры и Defender' }
)

function Select-NavPage {
    param([string]$PageName)
    $activeBg   = $bc.ConvertFromString('#1A2436')
    $activeFg   = $bc.ConvertFromString('#FFFFFF')
    $inactiveBg = [System.Windows.Media.Brushes]::Transparent
    $inactiveFg = $bc.ConvertFromString('#94A3B8')

    foreach ($entry in $script:NavMap) {
        $isCurrent = ($entry.Page -eq $PageName)
        $ui[$entry.Page].Visibility = if ($isCurrent) { 'Visible' } else { 'Collapsed' }
        $ui[$entry.Btn].Background  = if ($isCurrent) { $activeBg } else { $inactiveBg }
        $ui[$entry.Btn].Foreground  = if ($isCurrent) { $activeFg } else { $inactiveFg }
        if ($isCurrent) { $ui['TxtPageTitle'].Text = $entry.Title }
    }
}

$ui['NavHome'].Add_Click({ Select-NavPage 'PageHome' })
$ui['NavGames'].Add_Click({ Select-NavPage 'PageGames'; Update-GameProfilesGrid })
$ui['NavFps'].Add_Click({ Select-NavPage 'PageFps' })
$ui['NavDiag'].Add_Click({ Select-NavPage 'PageDiag' })
$ui['NavClean'].Add_Click({ Select-NavPage 'PageClean' })
$ui['NavStartup'].Add_Click({ Select-NavPage 'PageStartup'; Update-StartupList; Update-HeavyRamList })
$ui['NavAv'].Add_Click({ Select-NavPage 'PageAv'; Update-DownloadGuardUi })
Select-NavPage 'PageHome'

# --- Загрузка живых HUD-метрик железа при старте ---
function Update-HudHeaderSpecs {
    try {
        $cpu = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cpu) {
            $cpuShort = ($cpu.Name -replace '\(R\)|\(TM\)|CPU\s+', '' -replace '\s+', ' ').Trim()
            $ui['HudCpuText'].Text = $cpuShort
        }
        $gpu = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -notmatch 'Microsoft Basic' } | Select-Object -First 1
        if ($gpu) { $ui['HudGpuText'].Text = $gpu.Name }

        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
        $sysDisk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'" -ErrorAction SilentlyContinue
        $ramPart = if ($os) {
            $tot = [math]::Round($os.TotalVisibleMemorySize / 1MB, 0)
            $free = [math]::Round($os.FreePhysicalMemory / 1MB, 1)
            "ОЗУ: свободно $free/$tot ГБ"
        } else { '' }
        $diskPart = if ($sysDisk -and $sysDisk.Size -gt 0) {
            $df = [math]::Round($sysDisk.FreeSpace / 1GB, 0)
            " • $($sysDisk.DeviceID) $df ГБ"
        } else { '' }
        $ui['HudRamDiskText'].Text = "$ramPart$diskPart"
    } catch {}
}

# --- Вспомогательные функции UI ---
function Set-UiBusy {
    param([bool]$Busy, [string]$StatusText = '')
    $script:IsBusy = $Busy
    $buttons = @('BtnCheckUpdate', 'BtnInstallAutoMode', 'BtnUninstallAutoMode', 'BtnApplyComfort', 'BtnRevertComfort', 'BtnRunShieldNow', 'BtnOneClick', 'BtnGtaUltraBoost', 'BtnGtaUltraRevert', 'BtnDl2Boost', 'BtnDl2Revert', 'BtnRemoveMiner', 'BtnRunDiag', 'BtnMeasureClean', 'BtnRunClean', 'BtnApplyFps', 'BtnRevertFps', 'BtnDefenderQuick', 'BtnDefenderOffline')
    foreach ($b in $buttons) {
        if ($ui.ContainsKey($b)) { $ui[$b].IsEnabled = (-not $Busy) }
    }
    $ui['MainProgress'].Visibility = if ($Busy) { 'Visible' } else { 'Collapsed' }
    $ui['MainProgress'].IsIndeterminate = $Busy
    if ($StatusText) { $ui['TxtStatusBar'].Text = $StatusText }
}

function Convert-DiagItemsForView {
    param($Items)
    $list = New-Object System.Collections.ArrayList
    foreach ($i in $Items) {
        $badgeText = 'НОРМА'; $badgeBg = '#14532D'; $badgeFg = '#86EFAC'
        switch ($i.Severity) {
            'ALERT' { $badgeText = 'ТРЕВОГА';  $badgeBg = '#7F1D1D'; $badgeFg = '#FCA5A5' }
            'WARN'  { $badgeText = 'ВНИМАНИЕ'; $badgeBg = '#78350F'; $badgeFg = '#FDE68A' }
            'INFO'  { $badgeText = 'ИНФО';     $badgeBg = '#1E3A8A'; $badgeFg = '#BFDBFE' }
        }
        [void]$list.Add([PSCustomObject]@{
            BadgeText = $badgeText; BadgeBg = $badgeBg; BadgeFg = $badgeFg
            Header    = "[$($i.Category)] $($i.Title)"
            Summary   = $i.Summary; Details = $i.Details
        })
    }
    return $list
}

function Save-DiagReportToFile {
    param([string]$ReportText)
    $fileName = "Report_$(Get-Date -Format 'yyyy-MM-dd_HH-mm-ss').txt"
    $fullPath = Join-Path $script:ReportsDir $fileName
    [System.IO.File]::WriteAllText($fullPath, $ReportText, [System.Text.UTF8Encoding]::new($true))
    $script:LastReportPath = $fullPath
    $script:LastReportText = $ReportText
    return $fullPath
}

function Start-BackgroundJob {
    param(
        [string]$InitialStatus,
        [scriptblock]$WorkBlock,
        [hashtable]$Parameters = @{},
        [scriptblock]$OnCompleted
    )
    if ($script:IsBusy) { return }
    Set-UiBusy -Busy $true -StatusText $InitialStatus

    $sync = [hashtable]::Synchronized(@{ Status = $InitialStatus })
    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = 'STA'
    $rs.ThreadOptions = 'ReuseThread'
    $rs.Open()
    $rs.SessionStateProxy.SetVariable('AppDir', $script:AppDir)
    $rs.SessionStateProxy.SetVariable('SyncState', $sync)
    $rs.SessionStateProxy.SetVariable('JobParams', $Parameters)

    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript($WorkBlock)
    $async = $ps.BeginInvoke()

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(150)

    $timer.Add_Tick({
        if ($sync.Status) { $ui['TxtStatusBar'].Text = $sync.Status }
        if ($async.IsCompleted) {
            $timer.Stop()
            $result = $null; $errMsg = $null
            try {
                $output = $ps.EndInvoke($async)
                if ($ps.HadErrors -and $ps.Streams.Error.Count -gt 0) {
                    $errMsg = ($ps.Streams.Error | ForEach-Object { $_.ToString() }) -join "`r`n"
                }
                if ($output.Count -eq 1) { $result = $output[0] }
                elseif ($output.Count -gt 1) { $result = $output }
            } catch {
                $errMsg = $_.Exception.Message
            } finally {
                $ps.Dispose(); $rs.Close(); $rs.Dispose()
            }
            Set-UiBusy -Busy $false
            if ($OnCompleted) { & $OnCompleted $result $errMsg }
        }
    }.GetNewClosure())

    $timer.Start()
}

# --- Обработчики кнопок ---

function Update-AutoModeBadge {
    try {
        $st = Get-AutoGameModeStatus
        if ($st.IsInstalled -and $st.IsRunning) {
            $ui['TxtAutoModeBadge'].Text = 'АКТИВЕН В ТРЕЕ'
            $ui['TxtAutoModeBadge'].Foreground = $bc.ConvertFromString('#10B981')
            $ui['BtnInstallAutoMode'].Content = 'ОБНОВИТЬ И ПЕРЕУСТАНОВИТЬ АВТО-РЕЖИМ v7.0'
        } elseif ($st.IsInstalled) {
            $ui['TxtAutoModeBadge'].Text = 'УСТАНОВЛЕН (перезагрузи ПК)'
            $ui['TxtAutoModeBadge'].Foreground = $bc.ConvertFromString('#F59E0B')
            $ui['BtnInstallAutoMode'].Content = 'ОБНОВИТЬ И ЗАПУСТИТЬ АВТО-РЕЖИМ v7.0'
        } else {
            $ui['TxtAutoModeBadge'].Text = 'НЕ УСТАНОВЛЕН'
            $ui['TxtAutoModeBadge'].Foreground = $bc.ConvertFromString('#94A3B8')
            $ui['BtnInstallAutoMode'].Content = 'УСТАНОВИТЬ АВТО-ИГРОВОЙ РЕЖИМ v7.0 (1 КЛИК И ЗАБЫТЬ)'
        }
    } catch {}
}

# 0. ГЛАВНАЯ КНОПКА v7.0: УСТАНОВИТЬ АВТО-ИГРОВОЙ + ТИХИЙ РЕЖИМ (1 КЛИК И ЗАБЫТЬ)
$ui['BtnInstallAutoMode'].Add_Click({
    $params = @{
        SourceRootDir     = $script:RootDir
        NightQuietDefault = [bool]$ui['ChkNightQuietDefault'].IsChecked
    }
    $work = {
        . (Join-Path $AppDir 'Optimizer.ps1')
        . (Join-Path $AppDir 'GtaBooster.ps1')
        . (Join-Path $AppDir 'ComfortTweaks.ps1')
        . (Join-Path $AppDir 'AutoGameMode.ps1')
        $progress = { param($msg) $SyncState.Status = $msg }
        return Install-AutoGameMode -SourceRootDir $JobParams.SourceRootDir -NightQuietDefault $JobParams.NightQuietDefault -OnProgress $progress
    }
    Start-BackgroundJob -InitialStatus 'Устанавливаю Авто-игровой + Тихий режим v7.0 (1–2 мин)...' -WorkBlock $work -Parameters $params -OnCompleted {
        param($logText, $err)
        $ui['TxtAutoModeLog'].Visibility = 'Visible'
        if ($logText) { $ui['TxtAutoModeLog'].Text = $logText }
        elseif ($err) { $ui['TxtAutoModeLog'].Text = "Ошибка: $err" }
        Update-AutoModeBadge
        Update-HudHeaderSpecs
        $ui['TxtStatusBar'].Text = 'Готово! Иконка молнии появилась возле часов. Перезагрузи ПК 1 раз — дальше всё само!'
        [System.Windows.MessageBox]::Show("Авто-игровой + Тихий режим v7.0 установлен!`r`n`r`n• settings.xml НЕ трогался.`r`n• Применены ускорители + Комфорт Windows v7 (без Bing, рекламы, залипания Shift и приглушения Discord).`r`n• Программа скопирована в C:\PC-Helper, сторож папки «Загрузки» и авто-щит уже работают возле часов!`r`n• Перезагрузи компьютер 1 раз — дальше всё будет работать САМО!", 'PC-Helper v7.0 установлен', 'OK', 'Information') | Out-Null
    }
})

$ui['BtnUninstallAutoMode'].Add_Click({
    $confirm = [System.Windows.MessageBox]::Show('Удалить автозапуск PC-Helper из трея и вернуть стандартные настройки Windows?', 'Удаление авто-режима', 'YesNo', 'Question')
    if ($confirm -ne 'Yes') { return }
    $work = {
        . (Join-Path $AppDir 'Optimizer.ps1')
        . (Join-Path $AppDir 'GtaBooster.ps1')
        . (Join-Path $AppDir 'ComfortTweaks.ps1')
        . (Join-Path $AppDir 'AutoGameMode.ps1')
        $progress = { param($msg) $SyncState.Status = $msg }
        return Uninstall-AutoGameMode -OnProgress $progress
    }
    Start-BackgroundJob -InitialStatus 'Удаляю авто-режим и возвращаю стандарт Windows...' -WorkBlock $work -OnCompleted {
        param($logText, $err)
        $ui['TxtAutoModeLog'].Visibility = 'Visible'
        if ($logText) { $ui['TxtAutoModeLog'].Text = $logText }
        Update-AutoModeBadge
        $ui['TxtStatusBar'].Text = 'Авто-режим удалён, стандартные настройки Windows возвращены.'
    }
})

# 0б. КАРТОЧКА v7.0: КОМФОРТ И «РЕЗКИЙ» WINDOWS (100% ОБРАТИМО)
$ui['BtnApplyComfort'].Add_Click({
    $cOpts = @{
        CleanWindowsNoAds      = [bool]$ui['ChkComfortNoAds'].IsChecked
        SnappyUi               = [bool]$ui['ChkComfortSnappy'].IsChecked
        AudioAndDiscordComfort = [bool]$ui['ChkComfortAudio'].IsChecked
        KeepSmoothAnimations   = [bool]$ui['ChkComfortAnimations'].IsChecked
    }
    $work = {
        . (Join-Path $AppDir 'ComfortTweaks.ps1')
        return Invoke-ComfortTweaks -Options $JobParams.Opts
    }
    Start-BackgroundJob -InitialStatus 'Применяю Комфорт и «резкий» Windows v7.0...' -WorkBlock $work -Parameters @{ Opts = $cOpts } -OnCompleted {
        param($logText, $err)
        $ui['TxtComfortLog'].Visibility = 'Visible'
        $ui['TxtComfortLog'].Text = if ($logText) { $logText } else { "Ошибка: $err" }
        $ui['TxtStatusBar'].Text = 'Готово! Комфорт и «резкий» Windows v7.0 применён (для панели задач/Пуска эффект полностью проявится после перезапуска Проводника или перезагрузки).'
    }
})

$ui['BtnRevertComfort'].Add_Click({
    $confirm = [System.Windows.MessageBox]::Show('Вернуть стандартные настройки комфорта Windows (Bing, меню, залипание клавиш, звук Discord, скрытие расширений)?', 'Откат комфорта', 'YesNo', 'Question')
    if ($confirm -ne 'Yes') { return }
    $work = {
        . (Join-Path $AppDir 'ComfortTweaks.ps1')
        return Restore-ComfortTweaks
    }
    Start-BackgroundJob -InitialStatus 'Откатываю настройки комфорта к стандарту Windows...' -WorkBlock $work -OnCompleted {
        param($logText, $err)
        $ui['TxtComfortLog'].Visibility = 'Visible'
        $ui['TxtComfortLog'].Text = if ($logText) { $logText } else { "Ошибка: $err" }
        $ui['TxtStatusBar'].Text = 'Настройки комфорта возвращены к стандарту Windows.'
    }
})

# 1. ГЛАВНАЯ КНОПКА: ВСЁ В 1 КЛИК (Проверка + Очистка + Максимальный безопасный FPS)
$ui['BtnOneClick'].Add_Click({
    $work = {
        . (Join-Path $AppDir 'Diagnostics.ps1')
        . (Join-Path $AppDir 'Optimizer.ps1')

        $progress = { param($msg) $SyncState.Status = $msg }

        & $progress 'Шаг 1/4: Создаю точку восстановления Windows (страховка)...'
        $rp = New-SafeRestorePoint -Description 'PC-Helper 1-Click автозащита'

        & $progress 'Шаг 2/4: Досконально проверяю ПК (17 проверок на ратник, майнер и железо)...'
        $diag = Invoke-FullDiagnostics -OnProgress $progress

        & $progress 'Шаг 3/4: Чищу временный мусор, кэш шейдеров AMD/DirectX и Discord...'
        $clean = Invoke-SafeCleanup -SelectedIds @('UserTemp', 'WinTemp', 'Shaders', 'DiscordCache', 'WerLogs') -OnProgress $progress

        & $progress 'Шаг 4/4: Применяю максимальную безопасную прокачку FPS (Xeon + RX 570 + сеть)...'
        $fpsLog = Invoke-FpsTweaks -Options @{
            CreateRestorePoint = $false
            CpuAndPower        = $true
            MmcssPriority      = $true
            GpuAmdBoost        = $true
            GameModeAndNoDvr   = $true
            SsdAndMemory       = $true
            VisualEffects      = $false
            NetworkGaming      = $true
            RawMouse           = $false
        } -OnProgress $progress

        return [PSCustomObject]@{
            RestorePoint = $rp
            Diag         = $diag
            Clean        = $clean
            FpsLog       = $fpsLog
        }
    }

    Start-BackgroundJob -InitialStatus 'Запускаю полную проверку и максимальную прокачку FPS...' -WorkBlock $work -OnCompleted {
        param($res, $err)
        if ($err -and -not $res) {
            $ui['TxtStatusBar'].Text = "Ошибка: $err"
            [System.Windows.MessageBox]::Show("Произошла ошибка:`r`n$err", 'PC-Helper', 'OK', 'Error') | Out-Null
            return
        }

        $diag  = $res.Diag
        $clean = $res.Clean
        $reportPath = Save-DiagReportToFile -ReportText $diag.ReportText
        $v = $diag.Verdict

        $ui['ListDiag'].ItemsSource = Convert-DiagItemsForView -Items $diag.Items
        $ui['TxtDiagSummary'].Text = "Ратник: $($v.RatStatus) | Майнер: $($v.MinerStatus) | Тревог: $($diag.AlertCount)"
        $ui['BtnSaveReport'].IsEnabled = $true
        $ui['TxtCleanLog'].Text = $clean.LogText
        $ui['TxtFpsLog'].Text = $res.FpsLog

        $ui['PanelQuickResult'].Visibility = 'Visible'
        if ($v.RatLevel -eq 2 -or $v.MinerLevel -eq 2) {
            $ui['TxtQuickVerdictTitle'].Text = 'ВНИМАНИЕ! Найдены серьёзные признаки угрозы — прочитай карточки ниже'
            $ui['TxtQuickVerdictTitle'].Foreground = $bc.ConvertFromString('#EF4444')
        } elseif ($v.RatLevel -eq 1 -or $v.MinerLevel -eq 1) {
            $ui['TxtQuickVerdictTitle'].Text = 'ПК прокачан и очищен, но есть подозрительные моменты — проверь карточки'
            $ui['TxtQuickVerdictTitle'].Foreground = $bc.ConvertFromString('#F59E0B')
        } else {
            $ui['TxtQuickVerdictTitle'].Text = 'Отлично! Ратников и майнеров не найдено, ПК прокачан на максимум FPS'
            $ui['TxtQuickVerdictTitle'].Foreground = $bc.ConvertFromString('#10B981')
        }

        $ui['TxtRatBadge'].Text = $v.RatStatus
        $ui['TxtRatBadge'].Foreground = $bc.ConvertFromString($v.RatColor)
        $ui['CardRat'].BorderBrush = $bc.ConvertFromString($v.RatColor)
        $ui['TxtRatDesc'].Text = $v.RatText

        $ui['TxtMinerBadge'].Text = $v.MinerStatus
        $ui['TxtMinerBadge'].Foreground = $bc.ConvertFromString($v.MinerColor)
        $ui['CardMiner'].BorderBrush = $bc.ConvertFromString($v.MinerColor)
        $ui['TxtMinerDesc'].Text = $v.MinerText

        $ui['TxtFpsBadge'].Text = "Освобождено $($clean.FreedText)"
        $ui['TxtFpsBadge'].Foreground = $bc.ConvertFromString($v.FpsColor)
        $ui['CardFps'].BorderBrush = $bc.ConvertFromString($v.FpsColor)
        $ui['TxtFpsDesc'].Text = @"
• Очистка: удалено $($clean.DeletedFiles) лишних файлов (освобождено $($clean.FreedText)).
• Прокачка FPS: «Максимальная производительность» + анти-парковка ядер CPU, высший приоритет игр MMCSS, отключение сна AMD ULPS, оптимизация SSD (SysMain) и сетевые твики TCPNoDelay.
• Заметки по системе и железу:
$($v.FpsText)
"@.Trim()

        $ui['TxtQuickActionAdvice'].Text = "$($v.ActionAdvice)`r`nОтчёт сохранён: $reportPath"
        $ui['TxtStatusBar'].Text = "Готово! Освобождено $($clean.FreedText). Перезагрузи ПК для 100% эффекта!"
        Update-HudHeaderSpecs
    }
})

$ui['BtnQuickOpenReport'].Add_Click({
    if ($script:LastReportPath -and (Test-Path -LiteralPath $script:LastReportPath)) {
        Start-Process explorer.exe -ArgumentList "/select,`"$($script:LastReportPath)`""
        Start-Process notepad.exe -ArgumentList "`"$($script:LastReportPath)`""
    } else {
        Start-Process explorer.exe -ArgumentList "`"$($script:ReportsDir)`""
    }
})
$ui['BtnQuickDrWeb'].Add_Click({ Start-Process 'https://free.drweb.ru/cureit/' })
$ui['BtnQuickShowDetails'].Add_Click({ Select-NavPage 'PageDiag' })

# 1а. КНОПКА ЗАКРЕПЛЕНИЯ ИДЕАЛЬНОГО settings.xml GTA V (ТОЛЬКО ЧТЕНИЕ)
$ui['BtnGtaUltraBoost'].Add_Click({
    $gtaRunning = @(Get-Process -Name 'GTA5', 'GTA5_Enhanced', 'ragemp_v', 'altv' -ErrorAction SilentlyContinue)
    if ($gtaRunning.Count -gt 0) {
        [System.Windows.MessageBox]::Show("Сначала закрой GTA V / Majestic RP, иначе игра не даст закрепить settings.xml!", 'Закрой игру', 'OK', 'Warning') | Out-Null
        return
    }
    $gtaOpts = @{
        UseBorderless   = [bool]$ui['ChkGtaBorderless'].IsChecked
        EnableAntiCrash = [bool]$ui['ChkGtaAntiCrash'].IsChecked
    }
    $work = {
        . (Join-Path $AppDir 'GtaBooster.ps1')
        return Invoke-GtaSettingsFpsBoost -UseBorderless $JobParams.UseBorderless -DisablePauseOnFocusLoss $JobParams.EnableAntiCrash -LockReadOnly $true
    }
    Start-BackgroundJob -InitialStatus 'Применяю идеальный settings.xml и закрепляю «Только чтение»...' -WorkBlock $work -Parameters $gtaOpts -OnCompleted {
        param($res, $err)
        if ($err -and -not $res) {
            $ui['TxtStatusBar'].Text = "Ошибка: $err"
            return
        }
        $ui['TxtGtaLog'].Visibility = 'Visible'
        $ui['TxtGtaLog'].Text = $res.LogText
        if ($res.Success) {
            $ui['TxtStatusBar'].Text = 'Идеальный settings.xml применён и закреплён «Только чтение»! Можно сразу заходить в игру.'
            [System.Windows.MessageBox]::Show("Готово! Идеальный settings.xml применён и закреплён атрибутом «Только чтение» — игра больше НЕ сможет его сбросить!`r`n`r`nПерезагрузка не требуется — можно сразу заходить на Majestic RP!", 'settings.xml закреплён', 'OK', 'Information') | Out-Null
        } else {
            $ui['TxtStatusBar'].Text = 'Файл settings.xml не найден — посмотри журнал ниже.'
        }
    }
})

$ui['BtnGtaUltraRevert'].Add_Click({
    $confirm = [System.Windows.MessageBox]::Show('Снять защиту «Только чтение» и восстановить старый settings.xml из бэкапа?', 'Откат settings.xml', 'YesNo', 'Question')
    if ($confirm -ne 'Yes') { return }
    $work = {
        . (Join-Path $AppDir 'GtaBooster.ps1')
        return Restore-GtaSettingsBackup
    }
    Start-BackgroundJob -InitialStatus 'Снимаю «Только чтение» и восстанавливаю бэкап settings.xml...' -WorkBlock $work -OnCompleted {
        param($txt, $err)
        $ui['TxtGtaLog'].Visibility = 'Visible'
        if ($txt) { $ui['TxtGtaLog'].Text = $txt }
        $ui['TxtStatusBar'].Text = 'Защита «Только чтение» снята, бэкап settings.xml восстановлен.'
    }
})

# 1б-dl2. КНОПКА ОПТИМИЗАЦИИ DYING LIGHT 2: STAY HUMAN (video.scr + GPU + Шейдеры)
$ui['BtnDl2Boost'].Add_Click({
    $dl2Running = @(Get-Process -Name 'DyingLightGame_x64_rwdi', 'DyingLightGame' -ErrorAction SilentlyContinue)
    if ($dl2Running.Count -gt 0) {
        [System.Windows.MessageBox]::Show("Сначала закрой Dying Light 2, иначе игра перезапишет файл video.scr при выходе!", 'Закрой игру', 'OK', 'Warning') | Out-Null
        return
    }
    $work = {
        . (Join-Path $AppDir 'Dl2Booster.ps1')
        return Invoke-Dl2FpsBoost -CleanShaders $true
    }
    Start-BackgroundJob -InitialStatus 'Оптимизирую Dying Light 2 (video.scr + приоритет RX 570 + кэш шейдеров)...' -WorkBlock $work -OnCompleted {
        param($res, $err)
        if ($err -and -not $res) {
            $ui['TxtStatusBar'].Text = "Ошибка оптимизации DL2: $err"
            return
        }
        $ui['TxtDl2Log'].Visibility = 'Visible'
        $ui['TxtDl2Log'].Text = $res.LogText
        if ($res.EditedFile) {
            $ui['TxtStatusBar'].Text = 'Dying Light 2 оптимизирован! Зайди в игру и в меню «Видео» выбери AMD FSR 2.0 -> Качество.'
            [System.Windows.MessageBox]::Show("Готово! Dying Light 2 оптимизирован под твой Xeon + RX 570 (8 ГБ)!`r`n`r`nВнутри игры зайди в Настройки -> Видео и выбери:`r`n• Масштабирование: AMD FSR 2.0 -> Качество`r`n• Дальность прорисовки (LOD): 40–60`r`n`r`nПосле этого игра пойдёт плавно (55–75 FPS) и без мыла!", 'Dying Light 2 оптимизирован', 'OK', 'Information') | Out-Null
        } else {
            $ui['TxtStatusBar'].Text = 'Кэш шейдеров очищен! После 1-го запуска Dying Light 2 нажми кнопку ещё раз для правки video.scr.'
        }
    }
})

$ui['BtnDl2Revert'].Add_Click({
    $confirm = [System.Windows.MessageBox]::Show('Восстановить исходный файл video.scr Dying Light 2 из бэкапа?', 'Откат video.scr', 'YesNo', 'Question')
    if ($confirm -ne 'Yes') { return }
    $work = {
        . (Join-Path $AppDir 'Dl2Booster.ps1')
        return Restore-Dl2VideoScrBackup
    }
    Start-BackgroundJob -InitialStatus 'Восстанавливаю бэкап video.scr...' -WorkBlock $work -OnCompleted {
        param($txt, $err)
        $ui['TxtDl2Log'].Visibility = 'Visible'
        if ($txt) { $ui['TxtDl2Log'].Text = $txt }
        $ui['TxtStatusBar'].Text = 'Откат video.scr завершён.'
    }
})

# 1в. АВТО-ОЧИСТКА РЕЗЕРВНОЙ ПАМЯТИ (STANDBY LIST — АНАЛОГ ISLC)
$script:AutoRamEnabled   = $false
$script:AutoRamPurges    = 0
$script:LastAutoRamPurge = [datetime]::MinValue

$script:AutoRamTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:AutoRamTimer.Interval = [TimeSpan]::FromSeconds(5)
$script:AutoRamTimer.Add_Tick({
    if (-not $script:AutoRamEnabled) { return }
    try {
        $snap = Get-RamStatusSnapshot
        $now = Get-Date
        $secsSinceLast = ($now - $script:LastAutoRamPurge).TotalSeconds
        if ($snap.FreeMb -gt 0 -and $snap.FreeMb -lt 2560 -and $secsSinceLast -ge 60) {
            $res = Invoke-StandbyMemoryPurge
            $script:LastAutoRamPurge = $now
            if ($res.Success) {
                $script:AutoRamPurges++
                $ui['TxtAutoRamStatus'].Text = "Активно (сверни окно и играй) • Свободно ОЗУ: $($res.AfterGb)/$($snap.TotalGb) ГБ • Авто-очисток: $($script:AutoRamPurges) (последняя в $($now.ToString('HH:mm:ss')))"
                Update-HudHeaderSpecs
            } else {
                $ui['TxtAutoRamStatus'].Text = $res.Message
            }
        } else {
            $ui['TxtAutoRamStatus'].Text = "Активно (сверни окно и играй) • Свободно ОЗУ: $($snap.FreeGb)/$($snap.TotalGb) ГБ • Авто-очисток за сессию: $($script:AutoRamPurges)"
        }
    } catch {}
})

$ui['BtnToggleAutoRam'].Add_Click({
    $script:AutoRamEnabled = (-not $script:AutoRamEnabled)
    if ($script:AutoRamEnabled) {
        $script:AutoRamTimer.Start()
        $ui['BtnToggleAutoRam'].Content = 'Остановить авто-очистку ОЗУ'
        $ui['TxtAutoRamBadge'].Text = 'АКТИВНО'
        $ui['TxtAutoRamBadge'].Foreground = $bc.ConvertFromString('#10B981')
        $res = Invoke-StandbyMemoryPurge
        $script:LastAutoRamPurge = Get-Date
        if ($res.Success) {
            $script:AutoRamPurges++
            $ui['TxtAutoRamStatus'].Text = "Авто-режим ВКЛЮЧЁН! $($res.Message) Сверни окно и заходи на Majestic RP."
            $ui['TxtStatusBar'].Text = 'Авто-очистка ОЗУ (как ISLC) активна — можно свернуть окно и играть.'
        } else {
            $ui['TxtAutoRamStatus'].Text = $res.Message
        }
        Update-HudHeaderSpecs
    } else {
        $script:AutoRamTimer.Stop()
        $ui['BtnToggleAutoRam'].Content = 'Включить авто-очистку ОЗУ для долгой игры'
        $ui['TxtAutoRamBadge'].Text = 'ВЫКЛ'
        $ui['TxtAutoRamBadge'].Foreground = $bc.ConvertFromString('#64748B')
        $ui['TxtAutoRamStatus'].Text = "Остановлено. Всего авто-очисток за сессию: $($script:AutoRamPurges)."
        $ui['TxtStatusBar'].Text = 'Авто-очистка ОЗУ остановлена.'
    }
})

$ui['BtnPurgeRamNow'].Add_Click({
    $res = Invoke-StandbyMemoryPurge
    $ui['TxtAutoRamStatus'].Text = $res.Message
    $ui['TxtStatusBar'].Text = $res.Message
    Update-HudHeaderSpecs
})

$window.Add_Closed({
    if ($script:AutoRamTimer) { $script:AutoRamTimer.Stop() }
})

# 1б. КНОПКА ТОЧЕЧНОГО УДАЛЕНИЯ НАЙДЕННОГО МАЙНЕРА winwm.scr
$ui['BtnRemoveMiner'].Add_Click({
    $work = {
        . (Join-Path $AppDir 'MinerRemover.ps1')
        $progress = { param($msg) $SyncState.Status = $msg }
        return Remove-DetectedMinerSafe -OnProgress $progress
    }
    Start-BackgroundJob -InitialStatus 'Удаляю майнер winwm.scr, сторожей и опасные исключения Defender...' -WorkBlock $work -OnCompleted {
        param($res, $err)
        if ($err -and -not $res) {
            $ui['TxtStatusBar'].Text = "Ошибка лечения: $err"
            return
        }
        $ui['TxtCureLog'].Visibility = 'Visible'
        $ui['TxtCureLog'].Text = $res.LogText

        $curePath = Join-Path $script:ReportsDir ("CureLog_$(Get-Date -Format 'yyyy-MM-dd_HH-mm-ss').txt")
        [System.IO.File]::WriteAllText($curePath, $res.LogText, [System.Text.UTF8Encoding]::new($true))

        if ($res.Respawned) {
            $ui['TxtStatusBar'].Text = 'ВНИМАНИЕ! Майнер попытался возродиться — скинь CureLog другу и запусти Dr.Web CureIt!'
            [System.Windows.MessageBox]::Show("Майнер попытался восстановиться — значит в системе есть скрытый сторож.`r`nЛог сохранён в reports\ — скинь его другу и запусти Dr.Web CureIt!", 'PC-Helper', 'OK', 'Warning') | Out-Null
        } else {
            $ui['TxtStatusBar'].Text = 'Майнер winwm.scr удалён! Перезагрузи ПК и сделай контрольную проверку.'
            [System.Windows.MessageBox]::Show("Готово! Майнер winwm.scr остановлен и удалён, опасные исключения Defender сняты.`r`n`r`nОбязательно ПЕРЕЗАГРУЗИ ПК, затем снова запусти диагностику и скинь новый отчёт другу!`r`nЛог лечения сохранён: $curePath", 'Майнер удалён', 'OK', 'Information') | Out-Null
        }
        Start-Process explorer.exe -ArgumentList "/select,`"$curePath`""
        Update-HudHeaderSpecs
    }
})

# 2. Страница «Прокачка FPS»
$ui['BtnApplyFps'].Add_Click({
    $opts = @{
        CreateRestorePoint = [bool]$ui['ChkRestorePoint'].IsChecked
        CpuAndPower        = [bool]$ui['ChkCpuPower'].IsChecked
        MmcssPriority      = [bool]$ui['ChkMmcss'].IsChecked
        GpuAmdBoost        = [bool]$ui['ChkGpuAmd'].IsChecked
        GameModeAndNoDvr   = [bool]$ui['ChkGameDvr'].IsChecked
        SsdAndMemory       = [bool]$ui['ChkSsdMem'].IsChecked
        VisualEffects      = [bool]$ui['ChkVisuals'].IsChecked
        NetworkGaming      = [bool]$ui['ChkNetGame'].IsChecked
        RawMouse           = [bool]$ui['ChkRawMouse'].IsChecked
    }
    $work = {
        . (Join-Path $AppDir 'Optimizer.ps1')
        $progress = { param($msg) $SyncState.Status = $msg }
        return Invoke-FpsTweaks -Options $JobParams.Opts -OnProgress $progress
    }
    Start-BackgroundJob -InitialStatus 'Применяю максимальные безопасные настройки FPS...' -WorkBlock $work -Parameters @{ Opts = $opts } -OnCompleted {
        param($logText, $err)
        if ($logText) { $ui['TxtFpsLog'].Text = $logText }
        $ui['TxtStatusBar'].Text = 'Прокачка FPS завершена! Перезагрузи ПК, чтобы все настройки вступили в силу.'
    }
})

$ui['BtnRevertFps'].Add_Click({
    $confirm = [System.Windows.MessageBox]::Show('Вернуть все игровые твики (питание, MMCSS, AMD ULPS, SysMain, сеть, GameBar, эффекты и мышь) к стандартным значениям Windows?', 'Откат настроек', 'YesNo', 'Question')
    if ($confirm -ne 'Yes') { return }
    $work = {
        . (Join-Path $AppDir 'Optimizer.ps1')
        $progress = { param($msg) $SyncState.Status = $msg }
        return Restore-DefaultWindowsSettings -OnProgress $progress
    }
    Start-BackgroundJob -InitialStatus 'Откатываю все настройки к стандарту Windows...' -WorkBlock $work -OnCompleted {
        param($logText, $err)
        if ($logText) { $ui['TxtFpsLog'].Text = $logText }
        $ui['TxtStatusBar'].Text = 'Стандартные настройки Windows возвращены.'
    }
})

# 3. Страница «Диагностика»
$ui['BtnRunDiag'].Add_Click({
    $work = {
        . (Join-Path $AppDir 'Diagnostics.ps1')
        $progress = { param($msg) $SyncState.Status = $msg }
        return Invoke-FullDiagnostics -OnProgress $progress
    }
    Start-BackgroundJob -InitialStatus 'Запускаю 17 глубоких проверок...' -WorkBlock $work -OnCompleted {
        param($diag, $err)
        if ($err -and -not $diag) {
            $ui['TxtStatusBar'].Text = "Ошибка диагностики: $err"
            return
        }
        $ui['ListDiag'].ItemsSource = Convert-DiagItemsForView -Items $diag.Items
        $v = $diag.Verdict
        $ui['TxtDiagSummary'].Text = "Ратник: $($v.RatStatus) | Майнер: $($v.MinerStatus) | Тревог: $($diag.AlertCount)"
        $script:LastReportText = $diag.ReportText
        $ui['BtnSaveReport'].IsEnabled = $true
        $ui['TxtStatusBar'].Text = "Проверка завершена. Ратник: $($v.RatStatus) | Майнер: $($v.MinerStatus)."
    }
})

$ui['BtnSaveReport'].Add_Click({
    if (-not $script:LastReportText) { return }
    $path = Save-DiagReportToFile -ReportText $script:LastReportText
    $ui['TxtStatusBar'].Text = "Отчёт сохранён: $path"
    Start-Process explorer.exe -ArgumentList "/select,`"$path`""
})

# 4. Страница «Очистка»
$ui['BtnMeasureClean'].Add_Click({
    $work = {
        . (Join-Path $AppDir 'Optimizer.ps1')
        $SyncState.Status = 'Подсчитываю объём мусора (ничего не удаляю)...'
        return Measure-CleanupTargets
    }
    Start-BackgroundJob -InitialStatus 'Подсчитываю объём мусора...' -WorkBlock $work -OnCompleted {
        param($res, $err)
        if (-not $res) { return }
        $sb = New-Object System.Text.StringBuilder
        [void]$sb.AppendLine('--- ПОДСЧЁТ МУСОРА (ещё ничего не удалено) ---')
        foreach ($item in $res.Items) { [void]$sb.AppendLine("• $($item.Name): $($item.SizeText)") }
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine("Всего можно безопасно освободить примерно: $($res.TotalText)")
        $ui['TxtCleanLog'].Text = $sb.ToString()
        $ui['TxtStatusBar'].Text = "Найдено около $($res.TotalText) мусора."
    }
})

$ui['BtnRunClean'].Add_Click({
    $ids = New-Object System.Collections.ArrayList
    if ($ui['ChkUserTemp'].IsChecked)  { [void]$ids.Add('UserTemp') }
    if ($ui['ChkWinTemp'].IsChecked)   { [void]$ids.Add('WinTemp') }
    if ($ui['ChkShaders'].IsChecked)   { [void]$ids.Add('Shaders') }
    if ($ui['ChkDiscord'].IsChecked)   { [void]$ids.Add('DiscordCache') }
    if ($ui['ChkWer'].IsChecked)       { [void]$ids.Add('WerLogs') }
    if ($ui['ChkWinUpdate'].IsChecked) { [void]$ids.Add('WinUpdateCache') }
    if ($ui['ChkRecycle'].IsChecked)   { [void]$ids.Add('RecycleBin') }

    if ($ids.Count -eq 0) {
        [System.Windows.MessageBox]::Show('Выбери хотя бы один пункт для очистки.', 'PC-Helper', 'OK', 'Information') | Out-Null
        return
    }
    if ($ids -contains 'RecycleBin') {
        $confirm = [System.Windows.MessageBox]::Show('Ты отметил очистку Корзины — все файлы внутри удалятся безвозвратно. Продолжить?', 'Подтверждение', 'YesNo', 'Warning')
        if ($confirm -ne 'Yes') { return }
    }

    $work = {
        . (Join-Path $AppDir 'Optimizer.ps1')
        $progress = { param($msg) $SyncState.Status = $msg }
        return Invoke-SafeCleanup -SelectedIds $JobParams.Ids -OnProgress $progress
    }
    Start-BackgroundJob -InitialStatus 'Очищаю выбранный мусор...' -WorkBlock $work -Parameters @{ Ids = @($ids) } -OnCompleted {
        param($res, $err)
        if ($res) {
            $ui['TxtCleanLog'].Text = $res.LogText
            $ui['TxtStatusBar'].Text = "Очистка завершена! Освобождено $($res.FreedText)."
            Update-HudHeaderSpecs
        }
    }
})

# 5. Страница «Автозагрузка и ОЗУ»
function Update-StartupList {
    try {
        $items = Get-UserStartupItems
        $ui['ListStartup'].ItemsSource = $items
        $ui['TxtStartupStatus'].Text = "Записей: $(@($items).Count)"
    } catch { $ui['TxtStartupStatus'].Text = "Ошибка: $($_.Exception.Message)" }
}

function Update-HeavyRamList {
    try {
        $apps = Get-HeavyUserApps
        $ui['ListHeavyRam'].ItemsSource = $apps
        $ui['TxtRamStatus'].Text = "Показаны топ-$(@($apps).Count) программ по ОЗУ (системные защищены)"
    } catch { $ui['TxtRamStatus'].Text = "Ошибка: $($_.Exception.Message)" }
}

$ui['BtnRefreshStartup'].Add_Click({ Update-StartupList })
$ui['BtnRefreshRam'].Add_Click({ Update-HeavyRamList; Update-HudHeaderSpecs })

$ui['BtnDisableStartup'].Add_Click({
    $sel = $ui['ListStartup'].SelectedItem
    if (-not $sel) { $ui['TxtStartupStatus'].Text = 'Кликни по программе в списке.'; return }
    if (-not $sel.IsEnabled) { $ui['TxtStartupStatus'].Text = 'Уже отключена.'; return }
    try {
        $msg = Set-UserStartupItemState -Name $sel.Name -Enable $false
        Update-StartupList
        $ui['TxtStartupStatus'].Text = $msg
    } catch {
        [System.Windows.MessageBox]::Show($_.Exception.Message, 'Защита', 'OK', 'Warning') | Out-Null
    }
})

$ui['BtnEnableStartup'].Add_Click({
    $sel = $ui['ListStartup'].SelectedItem
    if (-not $sel) { $ui['TxtStartupStatus'].Text = 'Кликни по отключённой программе.'; return }
    if ($sel.IsEnabled) { $ui['TxtStartupStatus'].Text = 'Уже включена.'; return }
    try {
        $msg = Set-UserStartupItemState -Name $sel.Name -Enable $true
        Update-StartupList
        $ui['TxtStartupStatus'].Text = $msg
    } catch {
        [System.Windows.MessageBox]::Show($_.Exception.Message, 'Ошибка', 'OK', 'Error') | Out-Null
    }
})

$ui['BtnKillHeavyApp'].Add_Click({
    $sel = $ui['ListHeavyRam'].SelectedItem
    if (-not $sel) { $ui['TxtRamStatus'].Text = 'Кликни по программе в списке выше.'; return }
    $confirm = [System.Windows.MessageBox]::Show("Закрыть «$($sel.ProcessName)» (освободит ~$($sel.MemoryText) ОЗУ)? Несохранённые данные в ней закроются.", 'Освободить ОЗУ', 'YesNo', 'Question')
    if ($confirm -ne 'Yes') { return }
    try {
        $msg = Stop-HeavyUserApp -ProcessName $sel.ProcessName
        Start-Sleep -Milliseconds 300
        Update-HeavyRamList
        Update-HudHeaderSpecs
        $ui['TxtRamStatus'].Text = $msg
    } catch {
        [System.Windows.MessageBox]::Show($_.Exception.Message, 'Защита', 'OK', 'Warning') | Out-Null
    }
})

# 6. Страница «Антивирусы» и Сторож папки «Загрузки» (v7.0)
function Update-DownloadGuardUi {
    try {
        $cfg = Load-GameProfilesConfig -RootDir $script:RootDir
        $ui['ChkDownloadGuardOn'].IsChecked = [bool]$cfg.DownloadGuardEnabled
        $ui['TxtVtApiKey'].Text             = [string]$cfg.VirusTotalApiKey
        if ($cfg.DownloadGuardEnabled) {
            $ui['TxtDlGuardBadge'].Text       = 'ВКЛЮЧЁН'
            $ui['TxtDlGuardBadge'].Foreground = $bc.ConvertFromString('#10B981')
        } else {
            $ui['TxtDlGuardBadge'].Text       = 'ВЫКЛЮЧЕН'
            $ui['TxtDlGuardBadge'].Foreground = $bc.ConvertFromString('#94A3B8')
        }
        $entries = @(Get-DownloadGuardLogEntries -RootDir $script:RootDir)
        $ui['ListDownloadLog'].ItemsSource = $entries
        $dlDir = Get-UserDownloadsFolderPath
        $ui['TxtDownloadGuardStatus'].Text = "Папка под охраной: $dlDir • Проверено файлов в журнале: $($entries.Count)"
    } catch {}
}

$ui['BtnSaveGuardSettings'].Add_Click({
    try {
        $cfg = Load-GameProfilesConfig -RootDir $script:RootDir
        $on  = [bool]$ui['ChkDownloadGuardOn'].IsChecked
        $key = $ui['TxtVtApiKey'].Text.Trim()
        Save-GameProfilesConfig -RootDir $script:RootDir -NightQuietMode $cfg.NightQuietMode -Games $cfg.Games -DownloadGuardEnabled $on -VirusTotalApiKey $key
        Update-DownloadGuardUi
        $ui['TxtDownloadGuardStatus'].Text = 'Сохранено! Трей-агент подхватит настройки Сторожа автоматически за 4 секунды.'
    } catch {
        $ui['TxtDownloadGuardStatus'].Text = "Ошибка сохранения: $($_.Exception.Message)"
    }
})

$ui['BtnOpenVtSite'].Add_Click({ Start-Process 'https://www.virustotal.com/gui/home/upload' })
$ui['BtnRefreshDlLog'].Add_Click({ Update-DownloadGuardUi })

$ui['ListDownloadLog'].Add_MouseDoubleClick({
    $sel = $ui['ListDownloadLog'].SelectedItem
    if ($sel -and $sel.VtUrl) {
        Start-Process $sel.VtUrl
    }
})

$ui['BtnRunShieldNow'].Add_Click({
    $work = {
        . (Join-Path $AppDir 'ComfortTweaks.ps1')
        return Invoke-DailySecurityShieldCheck -RootDir $JobParams.RootDir -Force
    }
    Start-BackgroundJob -InitialStatus 'Проверяю 4 критических флага безопасности (Defender, исключения, winwm.scr, hosts)...' -WorkBlock $work -Parameters @{ RootDir = $script:RootDir } -OnCompleted {
        param($res, $err)
        if ($res) {
            $ui['TxtDownloadGuardStatus'].Text = $res.Summary
            $ui['TxtStatusBar'].Text = $res.Summary
            $icon = if ($res.HasAlert) { 'Warning' } else { 'Information' }
            [System.Windows.MessageBox]::Show($res.Summary, 'Авто-щит PC-Helper v7.0', 'OK', $icon) | Out-Null
        } elseif ($err) {
            $ui['TxtDownloadGuardStatus'].Text = "Ошибка авто-щита: $err"
        }
    }
})

$ui['BtnOpenDrWeb'].Add_Click({ Start-Process 'https://free.drweb.ru/cureit/' })
$ui['BtnOpenKvrt'].Add_Click({ Start-Process 'https://www.kaspersky.ru/downloads/free-virus-removal-tool' })
$ui['BtnOpenAutoruns'].Add_Click({ Start-Process 'https://learn.microsoft.com/ru-ru/sysinternals/downloads/autoruns' })

$ui['BtnDefenderQuick'].Add_Click({
    $work = {
        $SyncState.Status = 'Выполняется быстрая проверка Windows Defender (1–3 минуты)...'
        Start-MpScan -ScanType QuickScan -ErrorAction Stop
        return 'Быстрая проверка Windows Defender завершена. Итоги доступны в «Безопасности Windows».'
    }
    Start-BackgroundJob -InitialStatus 'Запускаю быструю проверку Windows Defender...' -WorkBlock $work -OnCompleted {
        param($res, $err)
        $ui['TxtAvStatus'].Text = if ($err) { "Не удалось запустить Defender: $err" } else { $res }
        $ui['TxtStatusBar'].Text = 'Проверка Windows Defender завершена.'
    }
})

$ui['BtnDefenderOffline'].Add_Click({
    $confirm = [System.Windows.MessageBox]::Show(
        "Автономное сканирование Windows Defender СРАЗУ ПЕРЕЗАГРУЗИТ компьютер и проверит его до запуска Windows (~10–15 минут).`r`n`r`nСохрани открытые файлы. Запустить сейчас?",
        'Подтверждение перезагрузки', 'YesNo', 'Warning'
    )
    if ($confirm -ne 'Yes') { return }
    try {
        Start-MpWDOScan -ErrorAction Stop
        $ui['TxtAvStatus'].Text = 'Команда отправлена: компьютер скоро перезагрузится для глубокой проверки.'
    } catch {
        $ui['TxtAvStatus'].Text = "Не удалось запустить автономную проверку: $($_.Exception.Message)"
    }
})

# Кнопка проверки и установки обновления с GitHub
$ui['TxtVersionLabel'].Text = "v$(Get-LocalAppVersion -RootDir $script:RootDir) • Авто-игровой режим"

$ui['BtnCheckUpdate'].Add_Click({
    $work = {
        . (Join-Path $AppDir 'Updater.ps1')
        $SyncState.Status = 'Проверяю обновления на GitHub...'
        return Check-GitHubUpdate -AppDir $AppDir -RootDir $JobParams.RootDir
    }
    Start-BackgroundJob -InitialStatus 'Проверяю обновления на GitHub...' -WorkBlock $work -Parameters @{ RootDir = $script:RootDir } -OnCompleted {
        param($chk, $err)
        if (-not $chk) {
            $ui['TxtStatusBar'].Text = "Ошибка проверки обновлений: $err"
            return
        }
        if (-not $chk.Ok) {
            $ui['TxtStatusBar'].Text = $chk.Message
            [System.Windows.MessageBox]::Show($chk.Message, 'Обновление PC-Helper', 'OK', 'Warning') | Out-Null
            return
        }
        if (-not $chk.HasUpdate) {
            $ans = [System.Windows.MessageBox]::Show("$($chk.Message)`r`n`r`nВсё равно переустановить свежие файлы с GitHub?", 'Обновление PC-Helper', 'YesNo', 'Information')
            if ($ans -ne 'Yes') {
                $ui['TxtStatusBar'].Text = $chk.Message
                return
            }
        } else {
            $notesLine = if ($chk.Notes) { "`r`n`r`nЧто нового: $($chk.Notes)" } else { '' }
            $ans = [System.Windows.MessageBox]::Show("Найдена новая версия v$($chk.RemoteVersion) (у тебя сейчас v$($chk.LocalVersion))!$notesLine`r`n`r`nСкачать и обновить сейчас?", 'Доступно обновление!', 'YesNo', 'Question')
            if ($ans -ne 'Yes') { return }
        }

        $updWork = {
            . (Join-Path $AppDir 'Updater.ps1')
            $progress = { param($m) $SyncState.Status = $m }
            return Invoke-GitHubSelfUpdate -AppDir $AppDir -RootDir $JobParams.RootDir -OnProgress $progress
        }
        Start-BackgroundJob -InitialStatus 'Скачиваю и устанавливаю обновление...' -WorkBlock $updWork -Parameters @{ RootDir = $script:RootDir } -OnCompleted {
            param($updRes, $updErr)
            if ($updRes -and $updRes.Success) {
                $ui['TxtStatusBar'].Text = $updRes.Message
                [System.Windows.MessageBox]::Show("$($updRes.Message)`r`n`r`nОкно сейчас перезапустится с новой версией!", 'Обновление завершено', 'OK', 'Information') | Out-Null
                $mainPs = Join-Path $script:AppDir 'Main.ps1'
                Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-STA', '-File', "`"$mainPs`"")
                $window.Close()
            } else {
                $msg = if ($updRes) { $updRes.Message } else { $updErr }
                $ui['TxtStatusBar'].Text = $msg
                [System.Windows.MessageBox]::Show($msg, 'Ошибка обновления', 'OK', 'Error') | Out-Null
            }
        }
    }
})

# --- Страница «Игры и профили» ---
$script:GamesConfigState = $null

function Update-GameProfilesGrid {
    try {
        $script:GamesConfigState = Load-GameProfilesConfig -RootDir $script:RootDir
        $ui['ListGameProfiles'].ItemsSource = Convert-GamesForGrid -Games $script:GamesConfigState.Games
    } catch {}
}

function Set-SelectedGameProfile {
    param([string]$NewProfile)
    $sel = $ui['ListGameProfiles'].SelectedItem
    if (-not $sel) {
        $ui['TxtGameProfStatus'].Text = 'Сначала кликни по нужной игре в списке выше.'
        return
    }
    $updated = New-Object System.Collections.ArrayList
    foreach ($g in @($script:GamesConfigState.Games)) {
        if ($g.Id -eq $sel.Id -and $g.Name -eq $sel.Name) {
            [void]$updated.Add([PSCustomObject]@{ Id = $g.Id; Name = $g.Name; Processes = @($g.Processes); Profile = $NewProfile })
        } else {
            [void]$updated.Add($g)
        }
    }
    Save-GameProfilesConfig -RootDir $script:RootDir -NightQuietMode $script:GamesConfigState.NightQuietMode -Games @($updated)
    Update-GameProfilesGrid
    $ui['TxtGameProfStatus'].Text = "Сохранено! Для «$($sel.Name)» установлен профиль «$(Get-ProfileDisplayName $NewProfile)» — трей применит сам за 4 сек."
}

$ui['BtnProfMax'].Add_Click({ Set-SelectedGameProfile 'Max' })
$ui['BtnProfQuiet'].Add_Click({ Set-SelectedGameProfile 'Quiet' })
$ui['BtnProfLight'].Add_Click({ Set-SelectedGameProfile 'Light' })
$ui['BtnProfOff'].Add_Click({ Set-SelectedGameProfile 'Off' })

$ui['BtnProfDelete'].Add_Click({
    $sel = $ui['ListGameProfiles'].SelectedItem
    if (-not $sel) { $ui['TxtGameProfStatus'].Text = 'Выбери игру для удаления.'; return }
    $updated = @($script:GamesConfigState.Games | Where-Object { -not ($_.Id -eq $sel.Id -and $_.Name -eq $sel.Name) })
    Save-GameProfilesConfig -RootDir $script:RootDir -NightQuietMode $script:GamesConfigState.NightQuietMode -Games $updated
    Update-GameProfilesGrid
    $ui['TxtGameProfStatus'].Text = "Игра «$($sel.Name)» удалена из авто-режима."
})

$ui['BtnPickGameFile'].Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Title = 'Выбери ярлык игры с Рабочего стола или её .exe файл'
    $dlg.InitialDirectory = [Environment]::GetFolderPath('Desktop')
    $dlg.Filter = 'Игры и ярлыки (*.lnk;*.exe)|*.lnk;*.exe|Все файлы (*.*)|*.*'
    $dlg.DereferenceLinks = $false
    if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }

    $info = Resolve-GameFileSelection -SelectedPath $dlg.FileName
    if (-not $info.ProcessName) {
        $ui['TxtGameProfStatus'].Text = 'Не удалось определить .exe процесс из выбранного ярлыка (если это Steam-ярлык .url, выбери сам .exe файл в папке игры).'
        return
    }
    $rec = Get-AutoRecommendedGameProfile -GameName $info.Name -ProcessName $info.ProcessName -ExePath $info.ExePath
    $updated = New-Object System.Collections.ArrayList
    foreach ($g in @($script:GamesConfigState.Games)) { [void]$updated.Add($g) }
    [void]$updated.Add([PSCustomObject]@{
        Id        = 'Custom_' + (Get-Date -Format 'HHmmss')
        Name      = $info.Name
        Processes = @($info.ProcessName)
        Profile   = $rec.Profile
    })
    Save-GameProfilesConfig -RootDir $script:RootDir -NightQuietMode $script:GamesConfigState.NightQuietMode -Games @($updated)
    Update-GameProfilesGrid
    $ui['TxtGameProfStatus'].Text = "Добавлена «$($info.Name)» ($($info.ProcessName)) -> авто-профиль: $(Get-ProfileDisplayName $rec.Profile) ($($rec.Reason))."
})

$ui['BtnAddCustomGame'].Add_Click({
    $gName = $ui['TxtNewGameName'].Text.Trim()
    $gProc = ($ui['TxtNewGameProc'].Text.Trim() -replace '\.exe$', '')
    if (-not $gName -or -not $gProc) {
        $ui['TxtGameProfStatus'].Text = 'Впиши название игры и имя её процесса (например: cs2).'
        return
    }
    $procs = @($gProc -split '[,;]' | ForEach-Object { ($_.Trim() -replace '\.exe$', '') } | Where-Object { $_ })
    $rec = Get-AutoRecommendedGameProfile -GameName $gName -ProcessName ($procs -join ' ')
    $updated = New-Object System.Collections.ArrayList
    foreach ($g in @($script:GamesConfigState.Games)) { [void]$updated.Add($g) }
    [void]$updated.Add([PSCustomObject]@{
        Id        = 'Custom_' + (Get-Date -Format 'HHmmss')
        Name      = $gName
        Processes = $procs
        Profile   = $rec.Profile
    })
    Save-GameProfilesConfig -RootDir $script:RootDir -NightQuietMode $script:GamesConfigState.NightQuietMode -Games @($updated)
    Update-GameProfilesGrid
    $ui['TxtGameProfStatus'].Text = "Добавлена «$gName» -> авто-профиль: $(Get-ProfileDisplayName $rec.Profile) ($($rec.Reason))."
})

# Заполняем живые карточки железа, статус авто-режима и списки
Update-AutoModeBadge
Update-GameProfilesGrid
Update-DownloadGuardUi
Update-HudHeaderSpecs
Update-StartupList
Update-HeavyRamList

[void]$window.ShowDialog()
