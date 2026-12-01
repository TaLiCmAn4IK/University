using System.ComponentModel;
using System.Windows;
using System.Windows.Controls;
using Flux.ViewModels;

namespace Flux.Views;

public partial class AdminView : UserControl
{
    private AdminViewModel? _vm;

    public AdminView()
    {
        InitializeComponent();
        DataContextChanged += (_, _) => HookViewModel();
    }

    /// <summary>
    /// PasswordBox не поддерживает привязку Password (это сделано специально,
    /// чтобы пароль не попадал в граф объектов WPF). Передаём значение в
    /// ViewModel вручную и очищаем поле, когда ViewModel его сбрасывает.
    /// </summary>
    private void HookViewModel()
    {
        if (_vm != null) _vm.PropertyChanged -= ViewModel_PropertyChanged;
        _vm = DataContext as AdminViewModel;
        if (_vm != null) _vm.PropertyChanged += ViewModel_PropertyChanged;
    }

    private void ViewModel_PropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName != nameof(AdminViewModel.EditPassword) || _vm == null) return;

        // Синхронизируем PasswordBox и при очистке, и при случайной генерации.
        if (NewPasswordBox.Password != _vm.EditPassword)
            NewPasswordBox.Password = _vm.EditPassword;
    }

    private void NewPasswordBox_Changed(object sender, RoutedEventArgs e)
    {
        if (_vm != null) _vm.EditPassword = NewPasswordBox.Password;
    }
}
